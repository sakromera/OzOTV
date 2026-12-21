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
    @State private var activeSavedProviderName: String?
    @State private var syncWithICloud = ProviderCredentialsStore.isICloudSyncEnabled()
    @State private var appSettings = AppSettingsStore.load()
    @State private var networkMonitor = NetworkConstrainedMonitor()
    @State private var lanSync = NearbyProviderSync()
    @State private var store = IPTVStore()
    @State private var userStore = UserLibraryStore()
    @State private var downloadManager = DownloadManager()
    @State private var selectedSection: LibrarySection?
    @State private var liveDeskCategoryID: String?
    @State private var liveDeskPillID = LiveBroadcastDeskEngine.categoriesID
    @State private var liveLastFocusedFolderID: String?
    @State private var liveLastFocusedChannelID: String?
    @State private var storefrontFolderBySection: [LibrarySection: String] = [:]
    @State private var storefrontLastFolderBySection: [LibrarySection: String] = [:]
    @State private var storefrontLastItemBySection: [LibrarySection: String] = [:]
    @State private var contentFocusTrigger: Int = 0
    @State private var navFocusTrigger: Int = 0
    @State private var keepFocusInNavBar = true
    @State private var isSettlingLaunchNavFocus = false
    @State private var launchNavFocusTask: Task<Void, Never>?
    @State private var showingDiscover = false
    @State private var discoverHasLoadedOnce = false
    @State private var isConciergePlayback = false
    @State private var activeConciergeVibe: ConciergeVibe = .surprise
    @State private var conciergeReason = ""
    @State private var showingNoConciergeMatch = false
    @State private var selectedInSightPerson: InSightPerson?
    @State private var showingFavourites = false
    @State private var showingDownloads = false
    @State private var showingWatchHistory = false
    @State private var confirmClearHistoryAlert = false
    @State private var showingMyStuff = false
    @State private var selectedSmartHub: SmartHubMatch?
    @State private var deferredCatalogDeepLink: TopShelfPlayPayload?
    @State private var focusedStageItem: FocusedStageItem?
    @State private var stageFocusDebounceTask: Task<Void, Never>?
    @State private var ambientStageColor = Color(red: 0.06, green: 0.14, blue: 0.24)
    @State private var showingAppSettings = false
    @State private var showingSettings = false
    @State private var receivedProviderSetup: OzDeviceSetupPayload?
    @State private var showingTasteOnboarding = false
    @State private var showingSearchOverlay = false
    @State private var showingTVGuide = false
    @State private var showingCustomLists = false
    @State private var showingProfiles = false
    @State private var didShowProfilePickerOnLaunch = false
    @State private var postWatchPrompt: (section: LibrarySection, item: StreamItem)?
    @State private var postWatchDismissTask: Task<Void, Never>?
    @State private var companionQueueNotice: String?
    @State private var companionQueueNoticeTask: Task<Void, Never>?
    @State private var pinPromptMode: PINPromptMode?
    @State private var pendingPINAuthorizedAction: (() -> Void)?
    @State private var didApplyStartupScreen = false
    @State private var isResolvingLaunchProvider = true
    @State private var isPreparingLaunchExperience = true
    @State private var launchProgress: Double = 0.08
    @State private var launchStatusText: String = "Loading library…"
    @State private var providerSwitchTask: Task<SavedProviderIssue?, Never>?
    @State private var selectedItem: StreamItem?
    @State private var selectedPlaybackSection: LibrarySection = .live
    @State private var activePlaybackSeries: StreamItem?
    @State private var activeSeriesDetails: SeriesDetails?
    @State private var activeSeasonNumber: String?
    @State private var playbackStartOverrideSeconds: Double?
    @State private var playerControlsVisible = true
    @State private var playerChannelDrawerVisible = false
    @State private var playerInfoVisible = false
    @State private var playerOptionsVisible = false
    @State private var playerSubtitlesVisible = false
    @State private var playbackQueue: [StreamItem] = []
    @State private var selectedSeries: StreamItem?
    @State private var selectedMovie: StreamItem?
    @State private var selectedMovieQueue: [StreamItem] = []
    private enum HomeFocusTarget: Hashable {
        case continueWatching(String)
        case favourite(String)
        case recentLive(String)
        case downloadItem(String)
        case newMovie(String)
        case newSeries(String)
        case recommendation(String)
    }

    private enum PostWatchAction: Hashable {
        case loved, liked, notForMe
    }

    @State private var searchText = ""
    @State private var searchSectionFilter: LibrarySection? = nil
    @State private var asyncSearchResults: [LibrarySearchResult] = []
    @State private var asyncLiveProgrammeHits: [LiveBroadcastMatch] = []
    @State private var completedSearchKey: SearchRequestKey?
    @State private var programmeSearchTime = Date()
    @State private var isSearchInFlight = false
    @State private var activeKickoffReminder: ProgramReminder?
    @State private var alertedReminderIDs: Set<String> = []
    @State private var favouritesSectionFilter: LibrarySection? = nil
    @State private var savedPlaybackNotice: String?
    @State private var verifyingSavedEpisodeID: String?
    @State private var missingSavedEpisodes: Set<String> = []
    @State private var showHiddenCategories = false
    @State private var lastFocusedHomeTarget: HomeFocusTarget?
    @State private var lastFocusedDiscoverTarget: HomeFocusTarget?
    @State private var lastFocusedMyStuffID: String?
    @State private var lastFocusedFavouriteID: String?
    @State private var lastFocusedEpisodeBySeries: [String: String] = [:]
    @State private var homeFocusRestoreTask: Task<Void, Never>?
    @State private var myStuffFocusRestoreTask: Task<Void, Never>?
    @FocusState private var focusedSearchResultID: String?
    @FocusState private var focusedSearchField: Bool
    @FocusState private var focusedHomeTarget: HomeFocusTarget?
    @FocusState private var focusedHomeQuickStart: Bool
    @FocusState private var focusedFavouriteID: String?
    @FocusState private var focusedMyStuffID: String?
    @FocusState private var focusedPostWatchAction: PostWatchAction?

    init(pendingDeepLink: Binding<TopShelfPlayPayload?> = .constant(nil)) {
        _pendingDeepLink = pendingDeepLink
    }

    private let background = Color(red: 0.035, green: 0.045, blue: 0.075)

    private enum PINPromptMode: Identifiable {
        case configure
        case unlockHiddenCategories
        case unlockMovie(StreamItem, Bool)
        case unlockSeriesEpisode(StreamItem, String?, [StreamItem], StreamItem, Bool)
        case unlockHistory(WatchHistoryEntry, Bool)
        /// Gates a protected Settings change (rating limit, unhide all) behind the current parental PIN.
        case authorizeSettingsChange(String, () -> Void)

        var id: String {
            switch self {
            case .configure: return "configure"
            case .unlockHiddenCategories: return "unlockHiddenCategories"
            case .unlockMovie(let movie, let restart): return "unlockMovie-\(movie.id)-\(restart)"
            case .unlockSeriesEpisode(let ep, _, _, _, let restart): return "unlockEpisode-\(ep.id)-\(restart)"
            case .unlockHistory(let entry, let restart): return "unlockHistory-\(entry.id)-\(restart)"
            case .authorizeSettingsChange(let key, _): return "authorizeSettings-\(key)"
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

    private var showsSearch: Bool {
        (credentials.isComplete || store.isDemoMode)
            && !showingSettings
            && !showingAppSettings
            && selectedItem == nil
            && selectedSeries == nil
            && selectedMovie == nil
            && !showingFavourites
            && !showingDownloads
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
        if showingAppSettings {
            return "settings"
        }
        if showingMyStuff {
            return "my-stuff"
        }
        if showingDiscover {
            return "discover"
        }
        if showingFavourites {
            return "favourites"
        }
        if showingDownloads {
            return "downloads"
        }
        if showingWatchHistory {
            return "watch-history"
        }
        if isSearching {
            return "search-\(selectedSection?.id ?? "all")"
        }
        if let section = selectedSection {
            return "section-storefront-\(section.id)"
        }
        return "home"
    }

    private var pageTransition: AnyTransition {
        .opacity.combined(with: .scale(scale: 0.985))
    }

    private func remotePlaybackURL(for item: StreamItem, section: LibrarySection) -> URL? {
        // Defense-in-depth: never send a stale/foreign provider link to the player.
        // Always resolve the URL from the MATCHED live catalog item, never from a stale saved StreamItem.
        let catalogLoaded = store.items.values.contains { !$0.isEmpty }
        guard catalogLoaded else { return nil }
        // TV Guide Catch-Up replay items carry `"catchup-<channelID>-<epoch>"` and a generated timeshift URL for a live channel.
        if item.id.hasPrefix("catchup-"), let catchUpURL = item.directSource {
            let liveVerified = item.streamID.flatMap { store.item(withID: $0, in: .live) } != nil
            guard liveVerified else { return nil }
            return catchUpURL
        }
        let activeHost = URL(string: credentials.normalized.server)?.host?.lowercased()
        if section == .series {
            if credentials.isM3U, let matchedSeriesItem = store.catalogItem(matching: item, in: .series) {
                return store.playbackURL(for: matchedSeriesItem, section: .series, server: credentials.server, username: credentials.username, password: credentials.password)
            }
            guard let parent = activePlaybackSeries,
                  store.containsCatalogItem(parent, in: .series) else {
                return nil
            }
            if let verifiedEpisode = activeSeriesDetails?.allEpisodes.first(where: { $0.id == item.id }) {
                return store.playbackURL(for: verifiedEpisode, section: .series, server: credentials.server, username: credentials.username, password: credentials.password)
            }
            if !credentials.isM3U {
                if item.directSource == nil
                    || (activeHost != nil && item.directSource?.host?.lowercased() == activeHost) {
                    return store.playbackURL(for: item, section: .series, server: credentials.server, username: credentials.username, password: credentials.password)
                }
            }
            return nil
        }
        guard let matched = store.catalogItem(matching: item, in: section) else {
            return nil
        }
        return store.playbackURL(for: matched, section: section, server: credentials.server, username: credentials.username, password: credentials.password)
    }

    private func resolvePlaybackURL(for item: StreamItem, section: LibrarySection) -> URL? {
        if let local = downloadManager.localMediaURL(section: section, itemID: item.id) {
            return local
        }
        return remotePlaybackURL(for: item, section: section)
    }

    private func allowedLiveChannels(including current: StreamItem? = nil) -> [StreamItem] {
        let channels = LiveBroadcastDeskEngine.allChannels(
            store.items[.live] ?? [],
            liveCategories: store.categories[.live] ?? [],
            hiddenCategoryKeys: userStore.hiddenCategoryKeys,
            kidsMode: userStore.activeProfile.isKids
        )
        if let current, !channels.contains(where: { $0.id == current.id }) {
            return [current] + channels
        }
        return channels
    }

    private func clearTransientNavigationState() {
        verifyingSavedEpisodeID = nil
        selectedItem = nil
        selectedSection = nil
        selectedSeries = nil
        selectedMovie = nil
        activePlaybackSeries = nil
        activeSeriesDetails = nil
        activeSeasonNumber = nil
        playbackQueue = []
        selectedSmartHub = nil
        selectedInSightPerson = nil
        deferredCatalogDeepLink = nil
        showingTVGuide = false
        liveDeskCategoryID = nil
        liveDeskPillID = LiveBroadcastDeskEngine.categoriesID
        liveLastFocusedFolderID = nil
        liveLastFocusedChannelID = nil
        lastFocusedHomeTarget = nil
        storefrontFolderBySection = [:]
        storefrontLastFolderBySection = [:]
        storefrontLastItemBySection = [:]
        activeKickoffReminder = nil
    }

    @discardableResult
    private func saveProviderCredentials(
        _ updated: ProviderCredentials,
        syncWithICloud shouldSync: Bool,
        showSwitchNotice: Bool = true,
        pendingSetupBundle: OzSyncBundle? = nil,
        management: SavedProviderRequest? = nil
    ) -> Task<SavedProviderIssue?, Never>? {
        let clean = updated.normalized
        guard clean.isComplete else { return Task { .connection } }
        let explicitPairing = pendingSetupBundle != nil
        if management == nil && !explicitPairing && SavedProvidersStore.isRemoved(clean, includeICloud: shouldSync) {
            return nil
        }
        if let management, !explicitPairing, !management.appliesToSelection(credentials) {
            return Task {
                do throws(SavedProviderIssue) {
                    try SavedProvidersStore.commit(management, syncToICloud: syncWithICloud, updateSelection: false)
                    return nil
                } catch {
                    return error
                }
            }
        }
        let oldScopeKey = ProviderScopeKey.make(from: credentials, isDemoMode: store.isDemoMode)
        let newScopeKey = ProviderScopeKey.make(from: clean, isDemoMode: false)
        let isSameSelection = oldScopeKey == newScopeKey && !store.isDemoMode && userStore.activeProviderScopeKey == newScopeKey

        // Same provider (e.g. password or EPG offset edit): update in place without resetting user lists.
        if isSameSelection && management == nil && !explicitPairing {
            credentials = clean
            syncWithICloud = shouldSync
            ProviderCredentialsStore.save(credentials, syncWithICloud: shouldSync)
            let profiles = SavedProvidersStore.upsert(credentials: credentials, syncToICloud: shouldSync)
            activeSavedProviderName = SavedProviderProfile.displayName(for: credentials, in: profiles)
            refreshLANShareState()
            Task {
                await store.connect(
                    credentials: credentials,
                    forceRefresh: true,
                    refreshIntervalHours: appSettings.libraryRefreshHours
                )
                userStore.reconcileActiveCatalog(store: store, credentials: credentials)
                userStore.syncTopShelf(store: store, credentials: credentials, settings: appSettings, playbackURLProvider: resolvePlaybackURL)
            }
            return nil
        }

        // Transactional provider switch: stage & verify new provider BEFORE mutating active credentials or user data.
        providerSwitchTask?.cancel()
        userStore.isSwitchingProvider = true
        userStore.providerSwitchError = nil
        let targetName = management?.name ?? SavedProviderProfile.displayName(
            for: clean, in: SavedProvidersStore.load(includeICloud: shouldSync)
        )

        providerSwitchTask = Task {
            do {
                let staged = try await store.stageConnect(
                    credentials: clean,
                    forceRefresh: true,
                    refreshIntervalHours: appSettings.libraryRefreshHours,
                    lowDataActive: isLowDataActive,
                    requirePlayableCatalog: store.isDemoMode
                )
                try Task.checkCancellation()
                let profiles: [SavedProviderProfile]
                if let management {
                    if case .save(let draft) = management, staged.fromCache,
                       draft.original?.credentials.normalized != clean {
                        throw SavedProviderIssue.connection
                    }
                    profiles = try SavedProvidersStore.commit(management, syncToICloud: shouldSync, updateSelection: true)
                } else {
                    if !explicitPairing && SavedProvidersStore.isRemoved(clean, includeICloud: shouldSync) {
                        userStore.isSwitchingProvider = false
                        return nil
                    }
                    guard ProviderCredentialsStore.save(clean, syncWithICloud: shouldSync) else { throw SavedProviderIssue.storage }
                    profiles = SavedProvidersStore.upsert(credentials: clean, syncToICloud: shouldSync, allowReAdd: explicitPairing)
                }
                credentials = clean
                let committedName = SavedProviderProfile.displayName(for: clean, in: profiles)
                activeSavedProviderName = committedName
                syncWithICloud = shouldSync
                if !isSameSelection { clearTransientNavigationState() }
                let strippedEPG = store.commitStagedCatalog(
                    staged, credentials: credentials,
                    lowDataActive: isLowDataActive, stripDirectEPGOverrides: !isSameSelection
                )
                if isSameSelection {
                    userStore.reconcileActiveCatalog(store: store, credentials: credentials)
                    userStore.syncTopShelf(store: store, credentials: credentials, settings: appSettings, playbackURLProvider: resolvePlaybackURL)
                } else {
                    userStore.switchProvider(
                        toScopeKey: newScopeKey,
                        providerName: committedName,
                        newCatalog: store.items,
                        strippedDirectEPGCount: strippedEPG,
                        downloadManager: downloadManager,
                        iptvStore: store,
                        credentials: credentials,
                        settings: appSettings,
                        showNotice: showSwitchNotice && !userStore.activeProviderScopeKey.isEmpty && userStore.activeProviderScopeKey != newScopeKey,
                        playbackURLProvider: resolvePlaybackURL
                    )
                }
                if let pendingSetupBundle {
                    var mutableSettings = appSettings
                    let local = userStore.exportSyncBundle(credentials: clean, appSettings: mutableSettings)
                    let outcome = OzSyncMerger.merge(local: local, remote: pendingSetupBundle, allowCrossAccountOverride: true)
                    _ = userStore.applyMergedSyncBundle(outcome.merged, currentSettings: &mutableSettings, iptvStore: store, allowCrossAccount: true)
                    appSettings = mutableSettings
                    if var summary = providerSwitchResult {
                        summary.restoredFavouritesCount = userStore.favourites.count
                        summary.restoredHistoryCount = userStore.watchHistory.count
                        summary.unavailableSavedItemCount =
                            userStore.favourites.filter { !store.containsCatalogItem($0.item, in: $0.section) }.count
                            + userStore.watchHistory.filter { !store.containsCatalogItem($0.item, in: $0.section) }.count
                        userStore.pendingProviderSwitchSummary = summary
                    }
                }
                refreshLANShareState()
                userStore.isSwitchingProvider = false
                return nil
            } catch is CancellationError {
                return .connection
            } catch {
                userStore.isSwitchingProvider = false
                if management == nil {
                    userStore.providerSwitchError = "Could not switch to \(targetName): \(error.localizedDescription). Your previous provider was kept."
                }
                return (error as? SavedProviderIssue) ?? .connection
            }
        }
        return providerSwitchTask
    }

    private func activateDemoMode() {
        providerSwitchTask?.cancel()
        userStore.isSwitchingProvider = false
        let oldScopeKey = userStore.activeProviderScopeKey
        clearTransientNavigationState()
        store.loadDemoCatalog()
        if oldScopeKey != ProviderScopeKey.demo {
            userStore.switchProvider(
                toScopeKey: ProviderScopeKey.demo,
                providerName: "Demo Streams",
                newCatalog: store.items,
                downloadManager: downloadManager,
                iptvStore: store,
                credentials: credentials,
                settings: appSettings,
                showNotice: !oldScopeKey.isEmpty,
                playbackURLProvider: resolvePlaybackURL
            )
        }
    }

    private func handleRemovedSavedProvider(_ removed: SavedProviderProfile, clearCachedLibrary: Bool) {
        let selected = credentials
        let wasSelected = selected.isComplete && removed.id == SavedProviderProfile.profileID(for: selected)
        let removedScope = ProviderScopeKey.make(from: removed.credentials)
        let isRemovingActive = !store.isDemoMode && (wasSelected || (!removedScope.isEmpty && removedScope == userStore.activeProviderScopeKey))
        if wasSelected || isRemovingActive {
            ProviderCredentialsStore.clear()
            credentials = .empty
            activeSavedProviderName = nil
        }
        if isRemovingActive {
            providerSwitchTask?.cancel()
            userStore.isSwitchingProvider = false
            clearTransientNavigationState()
            store.clearLibrary(clearDiskCache: false)
            userStore.switchProvider(
                toScopeKey: "",
                providerName: "",
                newCatalog: [:],
                skipParkingOldProvider: true,
                downloadManager: downloadManager,
                iptvStore: store,
                credentials: .empty,
                settings: appSettings,
                showNotice: false,
                playbackURLProvider: resolvePlaybackURL
            )
        }
        if wasSelected || isRemovingActive { refreshLANShareState() }
        userStore.purgeDeletedProvider(
            credentials: wasSelected ? selected : removed.credentials,
            clearCachedLibrary: clearCachedLibrary,
            downloadManager: downloadManager,
            playbackURLProvider: resolvePlaybackURL
        )
    }

    private func refreshLANShareState() {
        // Advertise on home Wi-Fi for Companion remote, 2-way profile/taste/config sync, and Handoff
        lanSync.syncAccountKey = OzSyncAccountKey.make(from: credentials)
        lanSync.syncExchangeHandler = { incoming in
            var mutableSettings = appSettings
            let local = userStore.exportSyncBundle(credentials: credentials, appSettings: mutableSettings)
            let outcome = OzSyncMerger.merge(local: local, remote: incoming)
            if outcome.didChangeLocal {
                _ = userStore.applyMergedSyncBundle(outcome.merged, currentSettings: &mutableSettings, iptvStore: store)
                appSettings = mutableSettings
                let effective = userStore.effectiveSettingsForProfile(mutableSettings)
                userStore.refreshRecommendations(store: store, settings: effective)
                userStore.syncTopShelf(store: store, credentials: credentials, settings: effective, playbackURLProvider: resolvePlaybackURL)
            }
            return outcome.merged
        }
        lanSync.deviceSetupHandler = { setup in
            guard setup.credentials.isComplete, receivedProviderSetup == nil else { return false }
            lanSync.activeSetupPairingCode = nil
            receivedProviderSetup = setup
            return true
        }
        lanSync.startCompanionHost()
        lanSync.startCompanionBrowsing()
        if syncWithICloud && credentials.isComplete {
            lanSync.stopHandoffReceiver()
            lanSync.startSharing(credentials: credentials)
        } else {
            lanSync.stopSharing()
            lanSync.startHandoffReceiver()
        }
    }

    private func handleSyncedSettings(_ updated: AppSettings) {
        appSettings = updated
        let effective = userStore.effectiveSettingsForProfile(updated)
        userStore.syncTopShelf(store: store, credentials: credentials, settings: effective, playbackURLProvider: resolvePlaybackURL)
    }

    private func triggerDeviceSyncNow() async {
        await lanSync.syncNow(
            credentials: credentials,
            userStore: userStore,
            store: store,
            appSettings: appSettings,
            onSettingsUpdated: handleSyncedSettings
        )
    }

    private func triggerDeviceSyncIfDue(maxCooldownSeconds: TimeInterval? = nil) async {
        await lanSync.syncIfDue(
            credentials: credentials,
            userStore: userStore,
            store: store,
            appSettings: appSettings,
            maxCooldownSeconds: maxCooldownSeconds,
            onSettingsUpdated: handleSyncedSettings
        )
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
        if showingAppSettings { return .settings }
        if showingDiscover { return .discover }
        if selectedSection == .live { return .liveTV }
        if selectedSection == .movies { return .movies }
        if selectedSection == .series { return .series }
        if showingMyStuff || showingFavourites || showingDownloads || showingWatchHistory { return .myStuff }
        return .home
    }

    private var homeProviderName: String {
        if UITestLaunchConfig.isEnabled { return UITestCatalog.providerName }
        if store.isDemoMode { return t("Demo Streams") }
        guard credentials.isComplete else { return t("Add Provider") }
        return activeSavedProviderName ?? SavedProviderProfile.defaultName(for: credentials)
    }

    private var providerSwitchResult: ProviderSwitchSummary? {
        guard let summary = userStore.pendingProviderSwitchSummary,
              summary.applies(to: userStore.activeProviderScopeKey, profileID: userStore.activeProfile.id) else { return nil }
        return summary
    }

    private var showsCollapsibleSidebar: Bool {
        (credentials.isComplete || store.isDemoMode)
            && selectedItem == nil
            && selectedSeries == nil
            && selectedMovie == nil
            && selectedSmartHub == nil
            && !showingAppSettings
            && !isSearching
    }

    private func handleSidebarSelection(_ dest: TVSidebarDestination) {
        switch dest {
        case .search:
            keepFocusInNavBar = false
            showingSearchOverlay = true
        case .home:
            keepFocusInNavBar = true
            selectedSection = nil
            showingDiscover = false
            showingMyStuff = false
            showingFavourites = false
            showingDownloads = false
            showingWatchHistory = false
            showingSearchOverlay = false
            searchText = ""
        case .discover:
            let wasShowingDiscover = showingDiscover
            keepFocusInNavBar = true
            showingSearchOverlay = false
            selectedSection = nil
            showingMyStuff = false
            showingFavourites = false
            showingDownloads = false
            showingWatchHistory = false
            if !wasShowingDiscover {
                focusedStageItem = nil
                discoverHasLoadedOnce = false
            }
            showingDiscover = true
            if userStore.recommendations.pickedForYou.isEmpty {
                userStore.refreshRecommendations(store: store, settings: userStore.effectiveSettingsForProfile(appSettings), force: true)
            }
        case .liveTV:
            keepFocusInNavBar = true
            showingSearchOverlay = false
            showingDiscover = false
            showingMyStuff = false
            showingFavourites = false
            showingDownloads = false
            showingWatchHistory = false
            selectedSection = .live
        case .movies:
            keepFocusInNavBar = true
            showingSearchOverlay = false
            showingDiscover = false
            showingMyStuff = false
            showingFavourites = false
            showingDownloads = false
            showingWatchHistory = false
            selectedSection = .movies
        case .series:
            keepFocusInNavBar = true
            showingSearchOverlay = false
            showingDiscover = false
            showingMyStuff = false
            showingFavourites = false
            showingDownloads = false
            showingWatchHistory = false
            selectedSection = .series
        case .myStuff:
            keepFocusInNavBar = true
            showingSearchOverlay = false
            showingDiscover = false
            selectedSection = nil
            showingFavourites = false
            showingDownloads = false
            showingWatchHistory = false
            showingMyStuff = true
        case .playSomething:
            keepFocusInNavBar = false
            triggerPlaySomething(vibe: .surprise)
        case .profiles:
            keepFocusInNavBar = false
            showingProfiles = true
        case .providers:
            keepFocusInNavBar = false
            showingSettings = true
        case .settings:
            keepFocusInNavBar = false
            showingSearchOverlay = false
            showingAppSettings = true
        }
    }

    private func handleIncomingHandoff(_ payload: HandoffPlaybackPayload) {
        let catalogLoaded = store.items.values.contains { !$0.isEmpty }
        var playable = payload.item
        if payload.section != .series, catalogLoaded {
            guard let matched = store.catalogItem(matching: payload.item, in: payload.section) else { return }
            playable = matched
        } else if playable.directSource == nil, let url = payload.playbackURL, !url.isFileURL {
            playable.directSource = url
        }
        if payload.section == .movies && userStore.effectiveMaxMovieRating(settings: appSettings) != "all" {
            selectedItem = nil
            selectedSeries = nil
            selectedMovie = playable
            selectedMovieQueue = [playable]
            return
        }
        selectedPlaybackSection = payload.section
        activeSeriesDetails = nil
        activeSeasonNumber = payload.seasonNumber.map(String.init)
        playbackStartOverrideSeconds = payload.positionSeconds > 3 ? payload.positionSeconds : nil
        if payload.section == .series {
            let resolvedSeries: StreamItem? = payload.seriesItem
                ?? payload.seriesTitle.flatMap { title in
                    (store.items[.series] ?? []).first(where: { $0.name.caseInsensitiveCompare(title) == .orderedSame })
                }
            activePlaybackSeries = resolvedSeries
            if let resolvedSeries {
                playbackQueue = []
                selectedItem = playable
                loadSeriesQueueInBackground(for: resolvedSeries)
            } else {
                playbackQueue = [playable]
                selectedItem = playable
            }
        } else {
            activePlaybackSeries = nil
            playbackQueue = payload.section == .live ? allowedLiveChannels(including: playable) : [playable]
            selectedItem = playable
        }
    }

    private func toggleFavourite(_ item: StreamItem, in section: LibrarySection) {
        userStore.toggleFavourite(item, in: section, playbackURLProvider: resolvePlaybackURL)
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
        userStore.markAlreadyWatched(item, in: section, store: store, playbackURLProvider: resolvePlaybackURL)
        if appSettings.showSmartRecommendations {
            userStore.refreshRecommendations(store: store, settings: appSettings)
        }
        userStore.syncTopShelf(store: store, credentials: credentials, settings: appSettings, playbackURLProvider: resolvePlaybackURL)
    }

    private func dismissRecommendation(_ item: StreamItem, in section: LibrarySection) {
        userStore.dismissRecommendation(item, in: section, store: store)
        if appSettings.showSmartRecommendations {
            userStore.refreshRecommendations(store: store, settings: appSettings)
        }
        userStore.syncTopShelf(store: store, credentials: credentials, settings: appSettings, playbackURLProvider: resolvePlaybackURL)
    }

    private func handleDeepLink(_ payload: TopShelfPlayPayload) {
        guard payload.isValidForProvider(scopeKey: userStore.activeProviderScopeKey) else { return }
        didApplyStartupScreen = true
        didShowProfilePickerOnLaunch = true
        showingSearchOverlay = false
        searchText = ""
        showingAppSettings = false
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
            handleSidebarSelection(.liveTV)
            showingTVGuide = store.isTVGuideEnabled(for: credentials)
        case .openSearch:
            selectedItem = nil
            selectedSmartHub = nil
            selectedSeries = nil
            selectedMovie = nil
            showingSearchOverlay = true
        case .openSection:
            selectedItem = nil
            selectedSmartHub = nil
            selectedSeries = nil
            selectedMovie = nil
            showingMyStuff = false
            showingDiscover = false
            showingWatchHistory = false
            selectedSection = payload.section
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
                tasteProfile: userStore.tasteProfile,
                allowSynchronousBuild: true
            )
            if let requestedID = payload.hubID, let found = hubs.first(where: { $0.hub.id == requestedID }) {
                selectedSmartHub = found
            } else if let firstHub = hubs.first {
                selectedSmartHub = firstHub
            } else {
                selectedSection = .movies
            }
        case .openSeries:
            if store.items.values.allSatisfy(\.isEmpty) {
                deferredCatalogDeepLink = payload
                return
            }
            guard let freshSeries = store.catalogItem(matching: payload.item, in: .series) else { return }
            selectedItem = nil
            selectedMovie = nil
            activePlaybackSeries = freshSeries
            selectedSeries = freshSeries
        case .openMovie:
            if store.items.values.allSatisfy(\.isEmpty) {
                deferredCatalogDeepLink = payload
                return
            }
            guard let freshMovie = store.catalogItem(matching: payload.item, in: .movies) else { return }
            selectedItem = nil
            selectedSeries = nil
            selectedMovie = freshMovie
            selectedMovieQueue = [freshMovie]
        case .play:
            if store.items.values.allSatisfy(\.isEmpty) {
                deferredCatalogDeepLink = payload
                return
            }
            guard let freshItem = store.catalogItem(matching: payload.item, in: payload.section) else { return }
            selectedPlaybackSection = payload.section
            if payload.section == .series {
                // Open series detail so episodes are verified against live provider details (never play a stale/removed episode URL)
                selectedItem = nil
                selectedMovie = nil
                activePlaybackSeries = freshItem
                selectedSeries = freshItem
            } else if payload.section == .movies && userStore.effectiveMaxMovieRating(settings: appSettings) != "all" {
                selectedItem = nil
                selectedSeries = nil
                selectedMovie = freshItem
                selectedMovieQueue = [freshItem]
            } else {
                activePlaybackSeries = nil
                activeSeriesDetails = nil
                activeSeasonNumber = nil
                playbackStartOverrideSeconds = payload.resumeSeconds
                playbackQueue = [freshItem]
                selectedItem = freshItem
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
        let expectedGen = store.catalogGeneration
        Task {
            guard let details = try? await store.fetchSeriesDetails(
                seriesID: seriesItem.streamID ?? seriesItem.id,
                server: credentials.server,
                username: credentials.username,
                password: credentials.password
            ) else { return }
            guard store.catalogGeneration == expectedGen,
                  activePlaybackSeries?.id == seriesItem.id else { return }
            activeSeriesDetails = details
            if playbackQueue.isEmpty {
                playbackQueue = details.allEpisodes
            }
            if activeSeasonNumber == nil, let currentID = selectedItem?.id {
                activeSeasonNumber = details.seasonNumber(containing: currentID)
            }
        }
    }

    private var isShowingPostWatchPrompt: Bool {
        selectedItem == nil && postWatchPrompt != nil
    }

    private var canHandleExitCommand: Bool {
        isShowingPostWatchPrompt
            || selectedItem != nil
            || selectedSeries != nil
            || selectedMovie != nil
            || selectedSmartHub != nil
            || showingDiscover
            || showingMyStuff
            || showingFavourites
            || showingDownloads
            || showingWatchHistory
            || showingAppSettings
            || showingSearchOverlay
            || selectedSection != nil
    }

    private func handleExitCommand() {
        if isShowingPostWatchPrompt {
            postWatchDismissTask?.cancel()
            withAnimation(.easeOut(duration: 0.2)) {
                postWatchPrompt = nil
            }
        } else if selectedItem != nil {
            if playerSubtitlesVisible {
                playerSubtitlesVisible = false
            } else if playerOptionsVisible {
                playerOptionsVisible = false
            } else if playerInfoVisible {
                playerInfoVisible = false
            } else if playerChannelDrawerVisible {
                playerChannelDrawerVisible = false
            } else if playerControlsVisible && selectedPlaybackSection != .live {
                playerControlsVisible = false
            } else {
                keepFocusInNavBar = false
                selectedItem = nil
            }
        } else if selectedSeries != nil {
            keepFocusInNavBar = false
            selectedSeries = nil
            activePlaybackSeries = nil
            activeSeriesDetails = nil
        } else if selectedMovie != nil {
            keepFocusInNavBar = false
            selectedMovie = nil
            selectedMovieQueue = []
        } else if selectedSmartHub != nil {
            keepFocusInNavBar = false
            selectedSmartHub = nil
        } else if showingAppSettings {
            keepFocusInNavBar = true
            showingAppSettings = false
            navFocusTrigger &+= 1
        } else if showingDiscover {
            keepFocusInNavBar = true
            showingDiscover = false
            navFocusTrigger &+= 1
        } else if showingMyStuff {
            keepFocusInNavBar = true
            showingMyStuff = false
            navFocusTrigger &+= 1
        } else if showingFavourites {
            keepFocusInNavBar = false
            showingFavourites = false
            showingMyStuff = true
        } else if showingWatchHistory {
            keepFocusInNavBar = false
            showingWatchHistory = false
            showingMyStuff = true
        } else if showingDownloads {
            keepFocusInNavBar = false
            showingDownloads = false
            showingMyStuff = true
        } else if showingSearchOverlay {
            keepFocusInNavBar = true
            showingSearchOverlay = false
            searchText = ""
            navFocusTrigger &+= 1
        } else if selectedSection == .live, liveDeskCategoryID != nil {
            keepFocusInNavBar = false
            liveDeskCategoryID = nil
        } else if let sec = selectedSection, storefrontFolderBySection[sec] != nil {
            keepFocusInNavBar = false
            storefrontFolderBySection[sec] = nil
        } else if selectedSection != nil {
            keepFocusInNavBar = true
            selectedSection = nil
            navFocusTrigger &+= 1
        }
    }

    private var showsLaunchSplash: Bool {
        isPreparingLaunchExperience
            && selectedItem == nil
            && !showingSettings
            && (UITestLaunchConfig.simulateLaunchSplash || (!store.isDemoMode && (isResolvingLaunchProvider || credentials.isComplete)))
    }

    private func settleLaunchNavFocus() {
        launchNavFocusTask?.cancel()
        keepFocusInNavBar = true
        isSettlingLaunchNavFocus = true
        navFocusTrigger &+= 1
        launchNavFocusTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            isSettlingLaunchNavFocus = false
        }
    }

    private var launchLoadingOverlay: some View {
        let progress = min(max(launchProgress, 0.06), 1.0)
        return ZStack {
            background.ignoresSafeArea()

            RadialGradient(
                colors: [activeTheme.accent.opacity(0.20), activeTheme.accent.opacity(0.05), .clear],
                center: .center,
                startRadius: 20,
                endRadius: 460
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack(spacing: 20) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [activeTheme.accent, activeTheme.accent.opacity(0.72)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .shadow(color: activeTheme.accent.opacity(0.38), radius: 22, y: 8)
                        Image(systemName: "play.tv.fill")
                            .font(.system(size: 42, weight: .bold))
                            .foregroundStyle(background)
                    }
                    .frame(width: 86, height: 86)

                    Text("OzOTV")
                        .font(.system(size: 74, weight: .black, design: .rounded))
                        .tracking(1.2)
                        .foregroundStyle(.white)
                }

                if credentials.isComplete, !homeProviderName.isEmpty {
                    Text(homeProviderName)
                        .font(.system(size: 23, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.72))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 7)
                        .background(Color.white.opacity(0.08), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                        .padding(.top, 18)
                }

                // Single sleek glowing progress bar (no redundant spinner)
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.12))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [activeTheme.accent.opacity(0.85), activeTheme.accent, Color.white.opacity(0.85)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(28, 480 * progress))
                        .shadow(color: activeTheme.accent.opacity(0.55), radius: 10)
                        .animation(.easeOut(duration: 0.22), value: progress)
                }
                .frame(width: 480, height: 8)
                .padding(.top, 46)

                Text(launchStatusText)
                    .font(.system(size: 25, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(1)
                    .padding(.top, 18)
            }
            .padding(54)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func homeLaunchArtworkRequests() -> [OzArtworkCache.PrewarmRequest] {
        var requests: [OzArtworkCache.PrewarmRequest] = []
        var seen = Set<String>()

        let continueEntries = appSettings.showContinueWatchingOnHome ? userStore.continueWatching.filter(canResume) : []
        if let topResume = continueEntries.first, seen.insert("resume-\(topResume.id)").inserted {
            requests.append(.init(
                urls: [topResume.item.backdrop, topResume.item.artwork],
                fallbackTitle: topResume.item.name,
                allowIMDbRescue: topResume.section != .live
            ))
        }
        for entry in continueEntries.dropFirst().prefix(6) where seen.insert("cw-\(entry.id)").inserted {
            requests.append(.init(
                urls: [entry.episode?.artwork, entry.item.backdrop, entry.item.artwork],
                fallbackTitle: entry.item.name,
                allowIMDbRescue: entry.section != .live
            ))
        }
        for channel in userStore.liveNowChannels(in: store, limit: 6) where seen.insert("live-\(channel.id)").inserted {
            requests.append(.init(urls: [channel.artwork]))
        }
        for entry in userStore.myListVOD.prefix(8)
        where store.isSavedItemAvailable(entry.item, in: entry.section, downloads: downloadManager)
            && seen.insert("list-\(entry.id)").inserted {
            requests.append(.init(
                urls: [entry.item.artwork, entry.item.backdrop],
                fallbackTitle: entry.item.name,
                allowIMDbRescue: true
            ))
        }
        return requests
    }

    private var exitCommandAction: (() -> Void)? {
        guard canHandleExitCommand else { return nil }
        return { handleExitCommand() }
    }

    private var rootStageLayer: AnyView {
        AnyView(
        ZStack {
            // Subtle ambient dominant-color bleed (Apple TV+ / Apple Music craft)
            LinearGradient(
                colors: [ambientStageColor.opacity(0.45), background, background],
                startPoint: .topTrailing,
                endPoint: .bottomLeading
            )
            .ignoresSafeArea()
            .animation(.easeInOut(duration: 0.5), value: ambientStageColor)

            VStack(spacing: 12) {
                if showsCollapsibleSidebar {
                    TVFloatingGlassNavBar(
                        activeDestination: activeSidebarDestination,
                        activeProfileName: userStore.activeProfile.name,
                        activeProviderName: homeProviderName,
                        hasProviderSwitchResult: providerSwitchResult != nil,
                        isKidsProfile: userStore.activeProfile.isKids,
                        badgeCountMyStuff: userStore.favourites.count + downloadManager.downloads.count,
                        showDiscover: appSettings.showSmartRecommendations,
                        focusTrigger: navFocusTrigger,
                        defaultFocusEnabled: keepFocusInNavBar,
                        onSelect: handleSidebarSelection,
                        onMoveDown: {
                            launchNavFocusTask?.cancel()
                            isSettlingLaunchNavFocus = false
                            keepFocusInNavBar = false
                            if selectedSection != nil {
                                contentFocusTrigger &+= 1
                            } else if showingMyStuff {
                                contentFocusTrigger &+= 1
                            } else if !showingFavourites && !showingDownloads && !showingWatchHistory && !showingDiscover {
                                contentFocusTrigger &+= 1
                            } else if showingDiscover {
                                if let saved = lastFocusedDiscoverTarget {
                                    focusedHomeTarget = saved
                                } else if let picked = userStore.recommendations.pickedForYou.first {
                                    focusedHomeTarget = .recommendation("picked-\(picked.id)")
                                }
                            }
                        }
                    )
                    .id(showsLaunchSplash ? "nav-splash" : "nav-ready")
                }

                ZStack {
                    AnyView(currentPage)
                        .opacity(isSearching ? 0 : 1)
                        .disabled(isSearching)
                        .accessibilityHidden(isSearching)

                    if isSearching {
                        AnyView(searchResults)
                    }
                }
                .animation(.easeInOut(duration: 0.16), value: pageIdentity)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .focusSection()
            }
            .animation(.easeInOut(duration: 0.16), value: showsCollapsibleSidebar)
            .opacity(showsLaunchSplash ? 0 : 1)
            .disabled(isShowingPostWatchPrompt || showsLaunchSplash)
            .accessibilityHidden(isShowingPostWatchPrompt || showsLaunchSplash)
            .onChange(of: showsLaunchSplash) { wasShowing, isShowing in
                if wasShowing && !isShowing && keepFocusInNavBar {
                    settleLaunchNavFocus()
                }
            }
            .onChange(of: showingProfiles) { wasShowing, isShowing in
                if wasShowing && !isShowing && keepFocusInNavBar {
                    settleLaunchNavFocus()
                }
            }

            if showsLaunchSplash {
                launchLoadingOverlay
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .zIndex(90)
            }

            if selectedItem == nil && !showingDownloads {
                AnyView(floatingDownloadPopup)
            }

            if let queueNotice = companionQueueNotice {
                VStack {
                    HStack(spacing: 12) {
                        Image(systemName: "text.badge.plus")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(activeTheme.accent)
                        Text(queueNotice)
                            .font(.system(size: 26, weight: .semibold, design: .rounded))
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
                            .font(.system(size: 32, weight: .bold))
                            .foregroundStyle(.yellow)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("STARTING NOW · \(kickoff.channelName)")
                                .font(.system(size: 21, weight: .heavy, design: .rounded))
                                .foregroundStyle(activeTheme.accent)
                                .lineLimit(1)
                            Text(kickoff.programTitle)
                                .font(.system(size: 28, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 14)
                        Button {
                            let targetID = kickoff.channelID
                            withAnimation(.easeOut(duration: 0.2)) { activeKickoffReminder = nil }
                            userStore.cancelReminder(id: kickoff.id)
                            let channels = allowedLiveChannels()
                            if let ch = channels.first(where: { $0.id == targetID || $0.streamID == targetID }) {
                                select(ch, in: .live, queue: channels)
                            }
                        } label: {
                            Label("Tune Now", systemImage: "play.fill")
                                .font(.system(size: 24, weight: .bold, design: .rounded))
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
                                .font(.system(size: 23, weight: .bold))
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
                AnyView(
                OzTVModalShell(
                    style: .dialog(width: 860),
                    title: t("How was it?"),
                    subtitle: TopShelfEntry.cleanDisplayTitle(prompt.item.name),
                    onClose: {
                        postWatchDismissTask?.cancel()
                        withAnimation(.easeOut(duration: 0.2)) { postWatchPrompt = nil }
                    }
                ) {
                    VStack(alignment: .leading, spacing: 18) {
                        Text(t("Your rating sharpens future recommendations on all your devices."))
                            .font(.system(size: 22, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.68))

                        HStack(spacing: 16) {
                            Button {
                                submitPostWatchReaction(.loved, for: prompt)
                            } label: {
                                Label(t("Loved it"), systemImage: "heart.fill")
                                    .font(.system(size: 25, weight: .bold, design: .rounded))
                                    .foregroundStyle(.pink)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 18, verticalPadding: 14))
                            .focused($focusedPostWatchAction, equals: .loved)

                            Button {
                                submitPostWatchReaction(.liked, for: prompt)
                            } label: {
                                Label(t("Liked it"), systemImage: "hand.thumbsup.fill")
                                    .font(.system(size: 25, weight: .bold, design: .rounded))
                                    .foregroundStyle(activeTheme.accent)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 18, verticalPadding: 14))
                            .focused($focusedPostWatchAction, equals: .liked)

                            Button {
                                submitPostWatchReaction(.notForMe, for: prompt)
                            } label: {
                                Label(t("Not for me"), systemImage: "hand.thumbsdown.fill")
                                    .font(.system(size: 25, weight: .bold, design: .rounded))
                                    .foregroundStyle(.orange)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 18, verticalPadding: 14))
                            .focused($focusedPostWatchAction, equals: .notForMe)
                        }
                    }
                    .focusSection()
                }
                .onAppear {
                    DispatchQueue.main.async {
                        focusedPostWatchAction = .loved
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        if isShowingPostWatchPrompt && focusedPostWatchAction == nil {
                            focusedPostWatchAction = .loved
                        }
                    }
                }
                .onChange(of: focusedPostWatchAction) { oldVal, newVal in
                    // Once user actively navigates between reaction buttons, don't auto-dismiss mid-selection
                    if oldVal != nil && newVal != nil && oldVal != newVal {
                        postWatchDismissTask?.cancel()
                    }
                }
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
                .zIndex(30)
                )
            }
        }
        .preferredColorScheme(.dark)
        .environment(\.appLanguage, activeLanguage)
        .environment(\.ozTheme, activeTheme)
        .environment(\.locale, Locale(identifier: activeLanguage.localeIdentifier))
        .environment(\.layoutDirection, activeLanguage.isRTL ? .rightToLeft : .leftToRight)
        .onExitCommand(perform: exitCommandAction)
        )
    }

    private var rootWithSheets: AnyView {
        AnyView(
        rootStageLayer
        .alert(t("No matching titles"), isPresented: $showingNoConciergeMatch) {
            Button(t("Close"), role: .cancel) {}
        } message: {
            Text(t("Try a different pick."))
        }
        .alert(t("Unavailable"), isPresented: Binding(
            get: { savedPlaybackNotice != nil },
            set: { if !$0 { savedPlaybackNotice = nil } }
        ), presenting: savedPlaybackNotice) { _ in
            Button(t("Close"), role: .cancel) {}
        } message: { notice in
            Text(t(notice))
        }
        .onChange(of: appSettings) { previous, updated in
            if !UITestLaunchConfig.isEnabled {
                AppSettingsStore.save(updated)
            }
            if previous.showSmartRecommendations != updated.showSmartRecommendations {
                if updated.showSmartRecommendations {
                    userStore.refreshRecommendations(
                        store: store,
                        settings: userStore.effectiveSettingsForProfile(updated),
                        force: true
                    )
                } else {
                    showingDiscover = false
                }
            }
            if previous.topShelfStyle != updated.topShelfStyle
                || previous.topShelfContent != updated.topShelfContent
                || previous.showSmartRecommendations != updated.showSmartRecommendations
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
            guard !isResolvingLaunchProvider, let payload else { return }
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
        .fullScreenCover(isPresented: $showingSettings) {
            ProviderSettingsView(
                receivedSetup: $receivedProviderSetup,
                initialCredentials: credentials,
                initialSyncWithICloud: syncWithICloud,
                isDemoMode: store.isDemoMode,
                currentProviderName: homeProviderName,
                switchResult: providerSwitchResult,
                pendingDownloads: downloadManager.activeJobs.count,
                pendingReminders: userStore.programReminders.count,
                hostSync: lanSync,
                activeStats: ProviderSettingsView.ActiveStats(
                    liveCount: store.items[.live]?.count ?? 0,
                    moviesCount: store.items[.movies]?.count ?? 0,
                    seriesCount: store.items[.series]?.count ?? 0,
                    maxConnections: store.accountInfo?.reportedMaxConnections,
                    lastSyncedAt: store.lastLibrarySyncDate
                ),
                onTryDemo: {
                    if store.isDemoMode {
                        if credentials.isComplete {
                            if saveProviderCredentials(credentials, syncWithICloud: syncWithICloud, showSwitchNotice: false) == nil {
                                userStore.providerSwitchError = t("Could not connect. Check the address, sign-in details, and internet connection. No changes were saved.")
                            }
                            return
                        }
                        clearTransientNavigationState()
                        store.clearLibrary(clearDiskCache: false)
                        userStore.switchProvider(
                            toScopeKey: ProviderScopeKey.make(from: credentials),
                            providerName: SavedProviderProfile.defaultName(for: credentials),
                            newCatalog: [:],
                            downloadManager: downloadManager,
                            iptvStore: store,
                            credentials: credentials,
                            settings: appSettings,
                            playbackURLProvider: resolvePlaybackURL
                        )
                    } else {
                        activateDemoMode()
                    }
                },
                onRemoveProvider: handleRemovedSavedProvider
            ) { request, shouldSync, setupBundle in
                await saveProviderCredentials(
                    request.credentials, syncWithICloud: shouldSync, pendingSetupBundle: setupBundle, management: request
                )?.value
            }
            .environment(\.appLanguage, activeLanguage)
            .environment(\.ozTheme, activeTheme)
            .environment(\.locale, Locale(identifier: activeLanguage.localeIdentifier))
            .environment(\.layoutDirection, activeLanguage.isRTL ? .rightToLeft : .leftToRight)
        }
        .fullScreenCover(item: $pinPromptMode, onDismiss: {
            // Run PIN-authorized Settings actions only after the cover is gone so Settings can move focus.
            guard let action = pendingPINAuthorizedAction else { return }
            pendingPINAuthorizedAction = nil
            action()
        }) { mode in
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
                    case .unlockHistory(let entry, let startFromBeginning):
                        resumeHistoryEntry(entry, startFromBeginning: startFromBeginning, unlocked: true)
                    case .authorizeSettingsChange(_, let action):
                        pendingPINAuthorizedAction = action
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
        .fullScreenCover(isPresented: $showingTVGuide, onDismiss: {
            store.cancelGuideEPGLoad()
        }) {
            TVGuideView(
                store: store,
                userLibrary: userStore,
                credentials: credentials,
                onPlayChannel: { channel, _ in
                    if selectedSection == .live { liveLastFocusedChannelID = channel.id }
                    select(channel, in: .live, queue: allowedLiveChannels())
                },
                onPlayCatchUp: { channel, program, catchUpURL in
                    playGuideReplay(channel, program: program, url: catchUpURL, title: "\(channel.name) · \(program.title)")
                },
                onPlayMatchReplay: { channel, program, url in
                    showingTVGuide = false
                    playGuideReplay(channel, program: program, url: url, title: t("Match Replay"))
                }
            )
            .environment(\.appLanguage, activeLanguage)
            .environment(\.ozTheme, activeTheme)
        }
        .fullScreenCover(item: $selectedInSightPerson) { person in
            let excludedID = selectedItem?.id ?? selectedMovie?.id ?? selectedSeries?.id
            let initialMatches = InSightEngine.relatedTitles(
                for: person.name,
                excludingItemID: excludedID,
                items: store.items,
                categories: store.categories,
                mediaInfoCache: store.mediaInfoCache,
                hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                kidsMode: userStore.activeProfile.isKids
            )
            InSightPersonCatalogSheet(
                person: person,
                matches: initialMatches,
                loadMore: {
                    await store.resolveRelatedTitles(
                        for: person.name,
                        excludingItemID: excludedID,
                        hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                        kidsMode: userStore.activeProfile.isKids
                    )
                }
            ) { sec, chosen in
                selectedItem = nil
                select(chosen, in: sec, queue: [chosen])
            }
            .environment(\.appLanguage, activeLanguage)
            .environment(\.ozTheme, activeTheme)
        }
        .fullScreenCover(isPresented: $showingCustomLists) {
            CustomChannelListsView(
                store: store,
                userLibrary: userStore,
                credentials: credentials,
                onPlayChannel: { channel, _ in
                    if selectedSection == .live { liveLastFocusedChannelID = channel.id }
                    select(channel, in: .live, queue: allowedLiveChannels(including: channel))
                }
            )
            .environment(\.appLanguage, activeLanguage)
            .environment(\.ozTheme, activeTheme)
        }
        .fullScreenCover(isPresented: $showingProfiles) {
            UserProfilesSheet(
                userLibrary: userStore,
                parentalPIN: appSettings.parentalPIN,
                onPersonalizeProfile: appSettings.showSmartRecommendations ? {
                    showingTasteOnboarding = true
                } : nil
            ) { _ in
                let effective = userStore.effectiveSettingsForProfile(appSettings)
                userStore.refreshRecommendations(store: store, settings: effective)
                userStore.syncTopShelf(store: store, credentials: credentials, settings: effective, playbackURLProvider: resolvePlaybackURL)
            }
            .environment(\.appLanguage, activeLanguage)
            .environment(\.ozTheme, activeTheme)
        }
        )
    }

    var body: some View {
        rootWithSheets
        .onChange(of: selectedItem == nil) { _, isClosed in
            if isClosed {
                isConciergePlayback = false
            }
            if isClosed && postWatchPrompt != nil {
                postWatchDismissTask?.cancel()
                postWatchDismissTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(15))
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
        .onChange(of: userStore.syncMutationRevision) { _, _ in
            lanSync.scheduleDebouncedSync(
                credentials: credentials,
                userStore: userStore,
                store: store,
                appSettingsProvider: { appSettings },
                onSettingsUpdated: handleSyncedSettings
            )
        }
        .onChange(of: appSettings) { _, _ in
            lanSync.scheduleDebouncedSync(
                credentials: credentials,
                userStore: userStore,
                store: store,
                appSettingsProvider: { appSettings },
                onSettingsUpdated: handleSyncedSettings
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: NSUbiquitousKeyValueStore.didChangeExternallyNotification)) { notification in
            guard syncWithICloud else { return }
            if credentials.isComplete && SavedProvidersStore.cloudListChanged(notification) {
                activeSavedProviderName = SavedProviderProfile.displayName(
                    for: credentials, in: SavedProvidersStore.load()
                )
            }
            if userStore.syncFromICloud(store: store, credentials: credentials) {
                let effective = userStore.effectiveSettingsForProfile(appSettings)
                userStore.syncTopShelf(store: store, credentials: credentials, settings: effective, playbackURLProvider: resolvePlaybackURL)
            }
            Task { await triggerDeviceSyncNow() }
            let synced = ProviderCredentialsStore.load()
            if synced != credentials, synced.isComplete {
                saveProviderCredentials(synced, syncWithICloud: syncWithICloud, showSwitchNotice: true)
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else {
                lanSync.stopSharing()
                lanSync.stopHandoffReceiver()
                lanSync.stopCompanionHost()
                lanSync.stopCompanionBrowsing()
                return
            }
            downloadManager.refreshManifest()
            var triggeredConnect = false
            if syncWithICloud {
                if userStore.syncFromICloud(store: store, credentials: credentials) {
                    let effective = userStore.effectiveSettingsForProfile(appSettings)
                    userStore.syncTopShelf(store: store, credentials: credentials, settings: effective, playbackURLProvider: resolvePlaybackURL)
                }
                let synced = ProviderCredentialsStore.load()
                if synced != credentials, synced.isComplete {
                    triggeredConnect = true
                    saveProviderCredentials(synced, syncWithICloud: syncWithICloud, showSwitchNotice: true)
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
            if !triggeredConnect {
                userStore.scanNewEpisodesIfNeeded(store: store, credentials: credentials)
            }
            refreshLANShareState()
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                await triggerDeviceSyncIfDue(maxCooldownSeconds: 15)
            }
        }
        .onChange(of: store.lastLibrarySyncDate) { _, savedAt in
            missingSavedEpisodes.removeAll()
            if savedAt != nil {
                userStore.reconcileActiveCatalog(store: store, credentials: credentials)
            }
        }
        .onChange(of: selectedItem?.id) { _, id in
            if id != verifyingSavedEpisodeID { verifyingSavedEpisodeID = nil }
        }
        .task {
            // Hard overall cap (6s) so a slow/unreachable provider can never trap the user behind the launch splash
            let splashCap = Task { @MainActor in
                try? await Task.sleep(for: .seconds(6))
                if isPreparingLaunchExperience {
                    withAnimation(.easeOut(duration: 0.25)) {
                        isPreparingLaunchExperience = false
                    }
                }
            }
            defer {
                splashCap.cancel()
                isResolvingLaunchProvider = false
                withAnimation(.easeOut(duration: 0.25)) {
                    isPreparingLaunchExperience = false
                }
                if let payload = pendingDeepLink {
                    pendingDeepLink = nil
                    handleDeepLink(payload)
                }
            }
            if UITestLaunchConfig.isEnabled {
                didApplyStartupScreen = true
                didShowProfilePickerOnLaunch = true
                credentials = .empty
                activeSavedProviderName = UITestCatalog.providerName
                var testSettings = AppSettings.default
                testSettings.showSmartRecommendations = UITestLaunchConfig.enableDiscover
                testSettings.showProfilePickerOnLaunch = false
                appSettings = testSettings
                store.loadUITestCatalog()
                userStore.seedForUITest(skipHistory: UITestLaunchConfig.skipContinueWatching)
                if UITestLaunchConfig.simulateLaunchSplash {
                    launchProgress = 0.65
                    try? await Task.sleep(for: .milliseconds(350))
                    launchProgress = 1.0
                }
                return
            }
            syncWithICloud = ProviderCredentialsStore.isICloudSyncEnabled()
            credentials = ProviderCredentialsStore.load()
            if credentials.isComplete && SavedProvidersStore.isRemoved(credentials, includeICloud: syncWithICloud) {
                credentials = .empty
            }
            if credentials.isComplete {
                let profiles = SavedProvidersStore.upsert(credentials: credentials, syncToICloud: syncWithICloud, onlyIfMissing: true)
                activeSavedProviderName = SavedProviderProfile.displayName(for: credentials, in: profiles)
            } else {
                activeSavedProviderName = nil
                isPreparingLaunchExperience = false
            }
            userStore.syncFromICloud(store: store, credentials: credentials)
            refreshLANShareState()
            Task {
                try? await Task.sleep(for: .seconds(2))
                await triggerDeviceSyncIfDue()
            }

            userStore.syncTopShelf(settings: appSettings, playbackURLProvider: resolvePlaybackURL)
            if credentials.isComplete {
                let targetScope = ProviderScopeKey.make(from: credentials)
                downloadManager.adoptProviderScope(for: credentials)
                if !userStore.activeProviderScopeKey.isEmpty && userStore.activeProviderScopeKey != targetScope {
                    // Provider changed via iCloud while the app was closed: run full switch cleanup instead of mixing old ephemerals
                    _ = await saveProviderCredentials(credentials, syncWithICloud: syncWithICloud, showSwitchNotice: true)?.value
                    return
                }
                launchStatusText = t("Loading library…")
                launchProgress = 0.22
                await store.connect(
                    credentials: credentials,
                    refreshIntervalHours: appSettings.libraryRefreshHours,
                    lowDataActive: isLowDataActive
                )
                userStore.reconcileActiveCatalog(store: store, credentials: credentials)
                userStore.syncTopShelf(store: store, credentials: credentials, settings: userStore.effectiveSettingsForProfile(appSettings), playbackURLProvider: resolvePlaybackURL)
                userStore.scanNewEpisodesIfNeeded(store: store, credentials: credentials)

                if pendingDeepLink == nil && deferredCatalogDeepLink == nil && selectedItem == nil {
                    let artworkRequests = homeLaunchArtworkRequests()
                    if !artworkRequests.isEmpty {
                        launchProgress = 0.30
                        launchStatusText = t("Preparing Home artwork…")
                        await OzArtworkCache.shared.prewarm(requests: artworkRequests, timeout: .seconds(5)) { done, total in
                            let fraction = total > 0 ? Double(done) / Double(total) : 1.0
                            launchProgress = 0.30 + (fraction * 0.70)
                            launchStatusText = tf("Preparing Home artwork · {1} of {2}", "\(done)", "\(total)")
                        }
                    }
                }
                launchProgress = 1.0

                if let deferred = pendingDeepLink ?? deferredCatalogDeepLink {
                    pendingDeepLink = nil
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
                        let allLive = store.items[.live] ?? []
                        let lastID = userStore.lastChannelRecall.currentChannelID ?? userStore.lastChannelRecall.recentChannelIDs.first
                        if let lastID,
                           let lastChannel = allLive.first(where: { $0.id == lastID || $0.streamID == lastID }) {
                            select(lastChannel, in: .live, queue: allLive)
                        } else {
                            selectedSection = .live
                        }
                    default:
                        break
                    }
                    if keepFocusInNavBar && activeSidebarDestination != .home {
                        navFocusTrigger &+= 1
                    }
                }
            }
        }
        .alert(
            t("Provider Switch Cancelled"),
            isPresented: Binding(
                get: { userStore.providerSwitchError != nil },
                set: { if !$0 { userStore.providerSwitchError = nil } }
            )
        ) {
            Button(t("OK")) {
                userStore.providerSwitchError = nil
            }
        } message: {
            Text(userStore.providerSwitchError ?? "")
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
                                .font(.system(size: 36, weight: .bold))
                                .foregroundStyle(job.state == .paused ? .orange : activeTheme.accent)
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 10) {
                                    Text(job.displayTitle)
                                        .font(.system(size: 25, weight: .bold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Spacer(minLength: 8)
                                    Text(job.state == .paused ? t("Paused") : "\(Int(job.progress * 100))%")
                                        .font(.system(size: 24, weight: .heavy, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(job.state == .paused ? .orange : activeTheme.accent)
                                }
                                ProgressView(value: job.progress)
                                    .tint(job.state == .paused ? .orange : activeTheme.accent)
                                if !job.formattedTransferStats.isEmpty {
                                    Text(job.formattedTransferStats)
                                        .font(.system(size: 21, weight: .medium, design: .rounded))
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
                                .font(.system(size: 32, weight: .bold))
                                .foregroundStyle(.green)
                            Text("\(t("Downloaded")) · \(completedTitle)")
                                .font(.system(size: 25, weight: .bold))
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
                    receivedSetup: $receivedProviderSetup,
                    initialCredentials: credentials,
                    initialSyncWithICloud: syncWithICloud,
                    allowsCancel: false,
                    isDemoMode: store.isDemoMode,
                    currentProviderName: homeProviderName,
                    switchResult: providerSwitchResult,
                    pendingDownloads: downloadManager.activeJobs.count,
                    pendingReminders: userStore.programReminders.count,
                    hostSync: lanSync,
                    onTryDemo: { activateDemoMode() },
                    onRemoveProvider: handleRemovedSavedProvider
                ) { request, shouldSync, setupBundle in
                    await saveProviderCredentials(
                        request.credentials, syncWithICloud: shouldSync, pendingSetupBundle: setupBundle, management: request
                    )?.value
                }
                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 28))
                .overlay(
                    RoundedRectangle(cornerRadius: 28)
                        .stroke(.white.opacity(0.12), lineWidth: 1.5)
                )
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let item = selectedItem, item.id == verifyingSavedEpisodeID {
            VStack(spacing: 24) {
                ProgressView(t("Loading episodes…"))
                Button(t("Back")) { selectedItem = nil }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .task(id: item.id) { await verifySavedEpisode(item) }
        } else if let item = selectedItem {
            let neighbors = PlaybackQueue.neighbors(of: item, in: playbackQueue)
            let originalTitle = selectedPlaybackSection == .series ? (activePlaybackSeries ?? item) : item
            let primaryItem = store.catalogItem(matching: originalTitle, in: selectedPlaybackSection) ?? originalTitle
            let savedHistory = userStore.historyEntry(for: primaryItem.id, in: selectedPlaybackSection)
            let resumeSeconds: Double = {
                if let override = playbackStartOverrideSeconds {
                    return override
                }
                let savedPlayableID = selectedPlaybackSection == .series ? item.id : primaryItem.id
                return savedHistory?.resumeSeconds(forEpisodeID: savedPlayableID) ?? 0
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
                        return playbackQueue.isEmpty ? allowedLiveChannels(including: item) : playbackQueue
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
                    liveArtworkURL: selectedPlaybackSection == .live ? item.artwork : nil,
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
                    showingAspectOptions: $playerOptionsVisible,
                    showExternalSubtitlesSheet: $playerSubtitlesVisible,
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
                    loadMediaInfo: selectedPlaybackSection != .live && !item.id.hasPrefix("catchup-") ? {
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
                    onProgressUpdate: { position, duration, syncTopShelf, originScopeKey in
                        let nextSeason = neighbors.next.flatMap { activeSeriesDetails?.seasonNumber(containing: $0.id) }
                        let currentTitle = store.catalogItem(matching: primaryItem, in: selectedPlaybackSection) ?? primaryItem
                        userStore.updatePlaybackProgress(
                            section: selectedPlaybackSection,
                            item: currentTitle,
                            episode: selectedPlaybackSection == .series ? item : nil,
                            positionSeconds: position,
                            durationSeconds: duration,
                            nextEpisode: neighbors.next,
                            nextSeasonNumber: nextSeason,
                            playbackURL: url,
                            shouldSyncTopShelf: syncTopShelf,
                            expectedProviderScopeKey: originScopeKey,
                            playbackURLProvider: resolvePlaybackURL
                        )
                        if selectedPlaybackSection != .live, duration > 300, (position / duration) >= 0.80,
                           originScopeKey == userStore.activeProviderScopeKey,
                           !originScopeKey.isEmpty {
                            let entryID = "\(selectedPlaybackSection.id)-\(currentTitle.id)"
                            let alreadyRated = userStore.tasteProfile.lovedItemIDs.contains(entryID)
                                || userStore.tasteProfile.dislikedItemIDs.contains(entryID)
                            if !alreadyRated {
                                postWatchPrompt = (selectedPlaybackSection, currentTitle)
                            }
                        }
                    },
                    onBack: { selectedItem = nil },
                    currentProviderScopeKey: userStore.activeProviderScopeKey,
                    loadSiblingVariants: {
                        await store.resolveStackedVariants(for: item, in: selectedPlaybackSection)
                    },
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
                    onUpdatePreferredTrackLanguages: { audio, subtitle in
                        if let audio { appSettings.preferredAudioLanguage = audio }
                        if let subtitle { appSettings.preferredSubtitleLanguage = subtitle }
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
                .accessibilityIdentifier("tv.player.root")
                .id(pageIdentity)
                .transition(.opacity)
            } else {
                Color.black.overlay {
                    VStack(spacing: 24) {
                        Text(t("This stream does not have a playable URL."))
                            .font(.system(size: 32, weight: .semibold))
                            .foregroundStyle(.white)
                        Button(t("Back")) { selectedItem = nil }
                            .font(.system(size: 28, weight: .semibold))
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
                downloadManager: downloadManager,
                maxMovieRating: userStore.effectiveMaxMovieRating(settings: appSettings),
                initialFocusedEpisodeID: lastFocusedEpisodeBySeries[series.id],
                onEpisodeFocusChange: { episodeID in
                    lastFocusedEpisodeBySeries[series.id] = episodeID
                },
                onToggleFavourite: { resolvedSeries in
                    toggleFavourite(resolvedSeries, in: .series)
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
                    userStore.scanNewEpisodesIfNeeded(store: store, credentials: credentials, excludingSeriesID: series.id)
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
                relatedItems: store.moreLikeThis(
                    for: series,
                    section: .series,
                    anchorInfo: store.mediaInfoCache["\(LibrarySection.series.id)-\(series.id)"],
                    hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                    kidsMode: userStore.activeProfile.isKids,
                    tasteProfile: userStore.tasteProfile
                ),
                onSelectRelated: { related in
                    select(related, in: .series, queue: [related])
                },
                onSelectPerson: { person in
                    selectedInSightPerson = person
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
                downloadManager: downloadManager,
                maxMovieRating: userStore.effectiveMaxMovieRating(settings: appSettings),
                onToggleFavourite: {
                    toggleFavourite(movie, in: .movies)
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
                relatedItems: store.moreLikeThis(
                    for: movie,
                    section: .movies,
                    anchorInfo: store.mediaInfoCache["\(LibrarySection.movies.id)-\(movie.id)"],
                    hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                    kidsMode: userStore.activeProfile.isKids,
                    tasteProfile: userStore.tasteProfile
                ),
                onSelectRelated: { related in
                    select(related, in: .movies, queue: [related])
                },
                onSelectPerson: { person in
                    selectedInSightPerson = person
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
                hasTasteProfile: userStore.tasteProfile.hasCompletedOnboarding || userStore.tasteProfile.hasAnyPreferences,
                tasteSummary: userStore.tasteProfile.summaryText(language: activeLanguage),
                dismissedRecsCount: userStore.tasteProfile.dismissedItemIDs.count,
                onBack: {
                    keepFocusInNavBar = true
                    showingAppSettings = false
                    navFocusTrigger &+= 1
                },
                onEditProvider: { showingSettings = true },
                onToggleTVGuide: {
                    store.setTVGuideEnabled(!store.isTVGuideEnabled(for: credentials), credentials: credentials)
                    userStore.syncTopShelf(store: store, credentials: credentials, settings: appSettings, playbackURLProvider: resolvePlaybackURL)
                },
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
                onRequireParentalPIN: { key, action in
                    if appSettings.hasParentalPIN {
                        pinPromptMode = .authorizeSettingsChange(key, action)
                    } else {
                        action()
                    }
                },
                onSignOutProvider: {
                    providerSwitchTask?.cancel()
                    clearTransientNavigationState()
                    showingDiscover = false
                    showingMyStuff = false
                    showingFavourites = false
                    showingDownloads = false
                    showingWatchHistory = false
                    showingSearchOverlay = false
                    searchText = ""
                    ProviderCredentialsStore.clear()
                    store.clearLibrary(clearDiskCache: false)
                    credentials = .empty
                    activeSavedProviderName = nil
                    userStore.switchProvider(
                        toScopeKey: "",
                        providerName: "",
                        newCatalog: [:],
                        downloadManager: downloadManager,
                        iptvStore: store,
                        credentials: .empty,
                        settings: appSettings,
                        showNotice: false,
                        playbackURLProvider: resolvePlaybackURL
                    )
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
                lanSync: lanSync,
                onSyncDevicesNow: {
                    await triggerDeviceSyncNow()
                },
                onUnhideAllCategories: {
                    userStore.unhideAllCategories()
                    showHiddenCategories = false
                },
                onClearWatchHistory: {
                    userStore.clearHistory(playbackURLProvider: resolvePlaybackURL)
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
            .accessibilityIdentifier("tv.settings.root")
            .id(pageIdentity)
            .transition(pageTransition)
        } else if showingMyStuff {
            AnyView(myStuffScreen)
                .accessibilityIdentifier("tv.mystuff.root")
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
        } else if showingWatchHistory {
            AnyView(watchHistoryScreen)
                .id(pageIdentity)
                .transition(pageTransition)
        } else if showingDiscover {
            AnyView(discoverScreen)
                .id(pageIdentity)
                .transition(pageTransition)
        } else if let section = selectedSection {
            if section == .live {
                TVLiveBroadcastDeskView(
                    store: store,
                    userStore: userStore,
                    hasParentalPIN: appSettings.hasParentalPIN,
                    liveCachingMs: appSettings.liveCachingMs,
                    isLowDataActive: isLowDataActive,
                    isPreviewPaused: selectedItem != nil || showingTVGuide || showingCustomLists || showingProfiles || showingAppSettings || showingSettings || showingSearchOverlay || pinPromptMode != nil,
                    selectedFolderID: $liveDeskCategoryID,
                    showHiddenCategories: $showHiddenCategories,
                    selectedPillID: $liveDeskPillID,
                    lastFocusedFolderID: $liveLastFocusedFolderID,
                    lastFocusedChannelID: $liveLastFocusedChannelID,
                    focusTrigger: contentFocusTrigger,
                    autoFocusOnAppear: !keepFocusInNavBar,
                    onContentFocused: { keepFocusInNavBar = false },
                    resolvePlaybackURL: { ch in resolvePlaybackURL(for: ch, section: .live) },
                    onPlayFullscreen: { ch, queue in select(ch, in: .live, queue: queue) },
                    onOpenTVGuide: store.isTVGuideEnabled(for: credentials) ? { showingTVGuide = true } : nil,
                    onOpenCustomLists: { showingCustomLists = true },
                    onUnlockHiddenCategories: { pinPromptMode = .unlockHiddenCategories },
                    onToggleFavourite: { ch in toggleFavourite(ch, in: .live) }
                )
                .id(pageIdentity)
                .transition(pageTransition)
            } else {
                let folderBinding = Binding<String?>(
                    get: { storefrontFolderBySection[section] },
                    set: { storefrontFolderBySection[section] = $0 }
                )
                let lastFolderBinding = Binding<String?>(
                    get: { storefrontLastFolderBySection[section] },
                    set: { storefrontLastFolderBySection[section] = $0 }
                )
                let lastItemBinding = Binding<String?>(
                    get: { storefrontLastItemBySection[section] },
                    set: { storefrontLastItemBySection[section] = $0 }
                )
                TVMediaStorefrontView(
                    section: section,
                    store: store,
                    userStore: userStore,
                    downloadManager: downloadManager,
                    credentials: credentials,
                    appSettings: appSettings,
                    ambientColor: $ambientStageColor,
                    selectedFolderID: folderBinding,
                    showHiddenCategories: $showHiddenCategories,
                    lastFocusedFolderID: lastFolderBinding,
                    lastFocusedItemID: lastItemBinding,
                    focusTrigger: contentFocusTrigger,
                    autoFocusOnAppear: !keepFocusInNavBar,
                    onContentFocused: { keepFocusInNavBar = false },
                    onUnlockHiddenCategories: { pinPromptMode = .unlockHiddenCategories },
                    onSelectItem: { sec, item, queue in select(item, in: sec, queue: queue) },
                    onToggleFavourite: { item, sec in toggleFavourite(item, in: sec) },
                    onMarkAlreadyWatched: { item, sec in markAlreadyWatched(item, in: sec) },
                    onDismissRecommendation: { item, sec in dismissRecommendation(item, in: sec) }
                )
                .id(pageIdentity)
                .transition(pageTransition)
            }
        } else {
            AnyView(homeScreen)
                .id(pageIdentity)
                .transition(pageTransition)
        }
    }

    private func playGuideReplay(_ channel: StreamItem, program: EPGProgram, url: URL, title: String) {
        let replay = StreamItem(
            id: "catchup-\(channel.id)-\(Int(program.start.timeIntervalSince1970))",
            name: title,
            streamID: channel.streamID,
            categoryID: channel.categoryID,
            directSource: url,
            artwork: channel.artwork
        )
        selectedPlaybackSection = .movies
        activePlaybackSeries = nil
        activeSeriesDetails = nil
        activeSeasonNumber = nil
        playbackStartOverrideSeconds = 0
        playbackQueue = [replay]
        selectedItem = replay
    }

    private func select(_ item: StreamItem, in section: LibrarySection, queue: [StreamItem], startFromBeginning: Bool = false) {
        keepFocusInNavBar = false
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
            let directPlayRating = userStore.effectiveMaxMovieRating(settings: appSettings)
            let cachedRating = store.mediaInfoCache["\(LibrarySection.movies.id)-\(item.id)"]?.parentsGuide?.ageRating
            // A retired/synced `showMovieDetailsScreen == false` must never skip the parental gate in Movie Details.
            let needsParentalGate = directPlayRating != "all"
                && (ParentalRatingGuard.severityRank(for: cachedRating) == nil
                    || ParentalRatingGuard.isRestricted(ageRating: cachedRating, maxAllowed: directPlayRating))
            if appSettings.showMovieDetailsScreen || needsParentalGate {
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

    private func selectFavourite(_ entry: FavouriteEntry, queue: [StreamItem]) {
        guard store.isSavedItemAvailable(entry.item, in: entry.section, downloads: downloadManager) else {
            savedPlaybackNotice = "This item is not in your provider's current library. It is still saved."
            return
        }
        let current = store.catalogItem(matching: entry.item, in: entry.section) ?? entry.item
        let playableQueue = queue.compactMap { item in
            store.catalogItem(matching: item, in: entry.section)
                ?? (downloadManager.localMediaURL(section: entry.section, itemID: item.id) != nil ? item : nil)
        }
        select(current, in: entry.section, queue: playableQueue)
    }

    private func canResume(_ entry: WatchHistoryEntry) -> Bool {
        if downloadManager.localMediaURL(section: entry.section, itemID: entry.playableItem.id) != nil { return true }
        if entry.section == .series, let episode = entry.episode,
           missingSavedEpisodes.contains("\(entry.item.id)|\(episode.id)") { return false }
        return store.containsCatalogItem(entry.item, in: entry.section)
    }

    private func resumeHistoryEntry(_ entry: WatchHistoryEntry, startFromBeginning: Bool = false, unlocked: Bool = false) {
        guard canResume(entry) else {
            savedPlaybackNotice = "This item is not in your provider's current library. It is still saved."
            return
        }
        let maxRating = userStore.effectiveMaxMovieRating(settings: appSettings)
        if !unlocked, entry.section != .live, maxRating != "all" {
            let rating = store.mediaInfoCache[entry.id]?.parentsGuide?.ageRating
            if rating == nil || ParentalRatingGuard.isRestricted(ageRating: rating, maxAllowed: maxRating) {
                if appSettings.hasParentalPIN {
                    pinPromptMode = .unlockHistory(entry, startFromBeginning)
                } else {
                    showingProfiles = true
                }
                return
            }
        }
        verifyingSavedEpisodeID = nil
        let current = store.catalogItem(matching: entry.item, in: entry.section) ?? entry.item
        selectedPlaybackSection = entry.section
        playbackStartOverrideSeconds = startFromBeginning ? 0 : entry.resumeSeconds
        if entry.section == .series {
            guard let episode = entry.episode else {
                select(current, in: .series, queue: [])
                return
            }
            activePlaybackSeries = current
            activeSeriesDetails = nil
            activeSeasonNumber = entry.seasonNumber
            playbackQueue = []
            if downloadManager.localMediaURL(section: .series, itemID: episode.id) == nil {
                verifyingSavedEpisodeID = episode.id
            }
            selectedItem = episode
        } else {
            activePlaybackSeries = nil
            activeSeriesDetails = nil
            activeSeasonNumber = nil
            playbackQueue = [current]
            selectedItem = current
        }
    }

    private func verifySavedEpisode(_ saved: StreamItem) async {
        guard let parent = activePlaybackSeries else {
            selectedItem = nil
            return
        }
        let scope = userStore.activeProviderScopeKey
        let profile = userStore.activeProfile.id
        defer { if !Task.isCancelled, verifyingSavedEpisodeID == saved.id { verifyingSavedEpisodeID = nil } }
        do {
            let details = try await store.fetchSeriesDetails(
                seriesID: parent.streamID ?? parent.id,
                server: credentials.server,
                username: credentials.username,
                password: credentials.password
            )
            guard !Task.isCancelled, verifyingSavedEpisodeID == saved.id else { return }
            guard userStore.activeProviderScopeKey == scope, userStore.activeProfile.id == profile else {
                selectedItem = nil
                return
            }
            guard let episode = details.episode(matching: saved) else {
                missingSavedEpisodes.insert("\(parent.id)|\(saved.id)")
                selectedItem = nil
                savedPlaybackNotice = "This item is not in your provider's current library. It is still saved."
                return
            }
            activeSeriesDetails = details
            activeSeasonNumber = details.seasonNumber(containing: episode.id)
            playbackQueue = details.allEpisodes
            selectedItem = episode
        } catch {
            guard !Task.isCancelled, verifyingSavedEpisodeID == saved.id else { return }
            selectedItem = nil
            savedPlaybackNotice = (error as? ProviderHTTPStatusError)?.episodeListMessage(language: activeLanguage)
                ?? "Could not play this stream."
        }
    }

    private func columns(for section: LibrarySection) -> [GridItem] {
        section == .live
            ? Array(repeating: GridItem(.flexible(), spacing: 20), count: 4)
            : [GridItem(.adaptive(minimum: 225, maximum: 275), spacing: 22)]
    }

    private struct SearchRequestKey: Equatable {
        let query: String
        let section: LibrarySection?
        let catalogDate: Date?
        let guideDate: Date?
        let guideLinkCount: Int
        let providerScope: String
        let profileID: String
        let kids: Bool
        let hiddenCategories: Set<String>
    }

    private var searchResults: some View {
        let trimmedQuery = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let searchKey = SearchRequestKey(
            query: trimmedQuery, section: selectedSection, catalogDate: store.lastLibrarySyncDate,
            guideDate: store.epgLastSyncedAt, guideLinkCount: store.linkedEPGChannelByStreamID.count,
            providerScope: userStore.activeProviderScopeKey, profileID: userStore.activeProfile.id,
            kids: userStore.activeProfile.isKids, hiddenCategories: userStore.hiddenCategoryKeys
        )
        let resultsAreCurrent = !trimmedQuery.isEmpty && completedSearchKey == searchKey
        let titles = resultsAreCurrent ? asyncSearchResults : []
        let liveProgramHits = resultsAreCurrent ? asyncLiveProgrammeHits.compactMap { match -> LiveBroadcastMatch? in
            guard match.program.end > programmeSearchTime else { return nil }
            return LiveBroadcastMatch(
                channel: match.channel, program: match.program, isAiringNow: match.program.start <= programmeSearchTime,
                matchedVODMovie: match.matchedVODMovie
            )
        } : []
        let scopeBadge = selectedSection?.localizedName(in: activeLanguage) ?? t("All Titles")

        return VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 20) {
                Button {
                    showingSearchOverlay = false
                    searchText = ""
                    asyncSearchResults = []
                } label: {
                    Label(t("Back"), systemImage: "chevron.left")
                        .font(.system(size: 31, weight: .semibold))
                }
                .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 12))

                LibrarySearchField(
                    text: $searchText,
                    prompt: searchPrompt,
                    isFocused: $focusedSearchField,
                    onSubmit: {
                        focusedSearchResultID = asyncSearchResults.first?.id
                    },
                    onExit: {
                        focusedSearchField = false
                        showingSearchOverlay = false
                        searchText = ""
                    }
                )
                .frame(maxWidth: 780)

                Spacer(minLength: 12)

                HStack(spacing: 12) {
                    Text(scopeBadge)
                        .font(.system(size: 25, weight: .bold, design: .rounded))
                        .foregroundStyle(activeTheme.accent)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(activeTheme.accent.opacity(0.16), in: Capsule())

                    if !trimmedQuery.isEmpty {
                        if isSearchInFlight && titles.isEmpty {
                            ProgressView().tint(activeTheme.accent)
                        } else {
                            Text(tf("{1} titles", titles.count.formatted()))
                                .font(.system(size: 28, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .focusSection()

            if trimmedQuery.isEmpty {
                let promptTiles = ZeroQueryDiscoveryEngine.quickPromptTiles(
                    tasteProfile: userStore.tasteProfile,
                    kidsMode: userStore.activeProfile.isKids
                )
                let discoveryTop: [TopTenEntry] = appSettings.showSmartRecommendations
                    ? store.topTen(
                        sections: selectedSection.map { [$0] } ?? [.movies, .series],
                        hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                        kidsMode: userStore.activeProfile.isKids,
                        tasteProfile: userStore.tasteProfile
                    )
                    : []
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 28) {
                        VStack(alignment: .leading, spacing: 14) {
                            Text(t("Instant Vibes & Studios"))
                                .font(.system(size: 32, weight: .bold, design: .rounded))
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
                                                    .font(.system(size: 25, weight: .bold))
                                                    .foregroundStyle(accent)
                                                Text(t(tile.label))
                                                    .font(.system(size: 25, weight: .bold, design: .rounded))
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
                                    .font(.system(size: 34, weight: .bold, design: .rounded))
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
                if titles.isEmpty && liveProgramHits.isEmpty && (store.isLoading || isSearchInFlight || !resultsAreCurrent) {
                    ProgressView(isSearchInFlight ? t("Searching…") : t("Loading titles…"))
                        .font(.system(size: 31, weight: .medium))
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
                                            .font(.system(size: 26, weight: .bold))
                                    }
                                    .buttonStyle(OzButtonStyle(variant: effectiveSearchFilter == nil ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 10))

                                    ForEach(LibrarySection.allCases) { sec in
                                        let count = titles.filter { $0.section == sec }.count
                                        if count > 0 {
                                            Button {
                                                searchSectionFilter = sec
                                            } label: {
                                                Text("\(sec.localizedName(in: activeLanguage)) (\(count))")
                                                    .font(.system(size: 26, weight: .semibold))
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
                                                .font(.system(size: 36, weight: .bold, design: .rounded))
                                        }
                                        ScrollView(.horizontal, showsIndicators: false) {
                                            LazyHStack(spacing: 22) {
                                                ForEach(liveProgramHits) { match in
                                                    let hasAlert = userStore.hasReminder(for: match.program.id)
                                                    Button {
                                                        let now = Date()
                                                        guard match.program.end > now else {
                                                            programmeSearchTime = now
                                                            return
                                                        }
                                                        if match.program.start <= now {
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
                                                                guard match.program.start > Date.now else {
                                                                    programmeSearchTime = .now
                                                                    return
                                                                }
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
                                        .font(.system(size: 38, weight: .bold, design: .rounded))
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
                                                            .font(.system(size: 28, weight: .medium))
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
                                                        favourited ? t("Remove from My List") : t("Add to My List"),
                                                        systemImage: favourited ? "bookmark.slash" : "bookmark"
                                                    )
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
        .onExitCommand {
            focusedSearchField = false
            showingSearchOverlay = false
            searchText = ""
        }
        .onAppear {
            if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                DispatchQueue.main.async {
                    focusedSearchField = true
                }
            }
        }
        .task(id: searchKey) {
            guard !trimmedQuery.isEmpty else {
                asyncSearchResults = []
                asyncLiveProgrammeHits = []
                completedSearchKey = nil
                isSearchInFlight = false
                return
            }
            isSearchInFlight = true
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let scope = searchScope
            let itemsSnapshot = store.items
            let hiddenSnapshot = userStore.hiddenCategoryKeys
            let mediaSnapshot = store.mediaInfoCache
            let programmeSearch = (selectedSection == nil || selectedSection == .live)
                ? store.makeLiveProgrammeSearch(
                    query: trimmedQuery, hiddenCategoryKeys: hiddenSnapshot,
                    kidsMode: userStore.activeProfile.isKids, limit: 18
                )
                : nil
            let search = Task.detached(priority: .userInitiated) {
                let titles = scope.results(
                    matching: trimmedQuery,
                    items: itemsSnapshot,
                    hiddenCategoryKeys: hiddenSnapshot,
                    mediaInfoCache: mediaSnapshot
                )
                return (titles, programmeSearch?() ?? [])
            }
            let (computed, schedules) = await withTaskCancellationHandler {
                await search.value
            } onCancel: {
                search.cancel()
            }
            guard !Task.isCancelled else { return }
            asyncSearchResults = computed
            asyncLiveProgrammeHits = schedules
            programmeSearchTime = .now
            completedSearchKey = searchKey
            isSearchInFlight = false
        }
        .task(id: completedSearchKey) {
            while !Task.isCancelled {
                let now = Date()
                programmeSearchTime = now
                guard let next = asyncLiveProgrammeHits.lazy.flatMap({ [$0.program.start, $0.program.end] })
                    .filter({ $0 > now }).min() else { return }
                try? await Task.sleep(for: .seconds(next.timeIntervalSince(now)))
            }
        }
    }

    private func homeShelfID(for target: HomeFocusTarget) -> String {
        switch target {
        case .continueWatching: return "shelf-cw"
        case .favourite: return "shelf-mylist"
        case .recentLive: return "shelf-live"
        case .downloadItem: return "shelf-dl"
        case .newMovie: return "shelf-new-movies"
        case .newSeries: return "shelf-new-series"
        case .recommendation: return "shelf-cw"
        }
    }

    private var homeScreen: some View {
        let rawContinueEntries = appSettings.showContinueWatchingOnHome ? userStore.continueWatching.filter(canResume) : []
        let topResume = rawContinueEntries.first
        let newAlerts = userStore.activeNewEpisodeAlerts.filter {
            store.item(withID: $0.seriesID, in: .series) != nil
                && !(topResume?.section == .series && topResume?.item.id == $0.seriesID)
        }
        let newAlertSeriesIDs = Set(newAlerts.map(\.seriesID))
        // Deduplicate: skip the entry already shown in the top Resume card and series with a New Episode card
        let continueEntries = rawContinueEntries.filter { entry in
            entry.id != topResume?.id && !(entry.section == .series && newAlertSeriesIDs.contains(entry.item.id))
        }
        let upNextCount = newAlerts.count + continueEntries.count

        // Recent & Favourite Channels (strictly deduplicated, respects hidden categories & Kids mode)
        let liveNow = userStore.liveNowChannels(in: store, limit: 14)

        let myListEntries = userStore.myListVOD.filter {
            store.isSavedItemAvailable($0.item, in: $0.section, downloads: downloadManager)
        }

        let newMovies = store.freshReleases(
            in: .movies,
            hiddenCategoryKeys: userStore.hiddenCategoryKeys,
            kidsMode: userStore.activeProfile.isKids,
            limit: 16
        )
        let newSeries = store.freshReleases(
            in: .series,
            hiddenCategoryKeys: userStore.hiddenCategoryKeys,
            kidsMode: userStore.activeProfile.isKids,
            limit: 16
        )

        let hasAnyActivity = topResume != nil
            || upNextCount > 0
            || !liveNow.isEmpty
            || !myListEntries.isEmpty
            || downloadManager.hasAnyItems
            || !newMovies.isEmpty
            || !newSeries.isEmpty

        return VStack(spacing: 0) {
            if hasAnyActivity || !store.isLoading {
                homeQuickStart(resume: topResume)
            }

            ScrollViewReader { verticalProxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 22) {
                        if store.isLoading && !hasAnyActivity {
                            HStack(spacing: 16) {
                                ProgressView()
                                    .scaleEffect(1.2)
                                    .tint(activeTheme.accent)
                                Text(t("Loading your library…"))
                                    .font(.system(size: 28, weight: .semibold, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.78))
                            }
                            .padding(.horizontal, 26)
                            .padding(.vertical, 18)
                            .background(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .fill(Color.white.opacity(0.06))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                                            .stroke(Color.white.opacity(0.10), lineWidth: 1)
                                    )
                            )
                        }

                        // 1. Up Next (merged New Episodes + Continue Watching, zero duplicates)
                        if upNextCount > 0 {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(t("Up Next"))
                                        .font(.system(size: 36, weight: .bold, design: .rounded))
                                    Spacer()
                                    Text(tf(upNextCount == 1 ? "{1} title" : "{1} titles", upNextCount.formatted()))
                                        .font(.system(size: 25, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.65))
                                }

                                ScrollViewReader { rowProxy in
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        LazyHStack(spacing: 24) {
                                            ForEach(newAlerts) { alert in
                                                if let seriesItem = store.item(withID: alert.seriesID, in: .series)
                                                    ?? userStore.watchHistory.first(where: { $0.item.id == alert.seriesID })?.item {
                                                    Button {
                                                        lastFocusedHomeTarget = .recommendation("newep-\(alert.seriesID)")
                                                        selectedSeries = seriesItem
                                                    } label: {
                                                        ZStack(alignment: .bottomLeading) {
                                                            OzResilientImage(
                                                                urls: [seriesItem.backdrop, seriesItem.artwork],
                                                                contentMode: .fill,
                                                                fallbackTitle: seriesItem.name,
                                                                allowIMDbRescue: true
                                                            ) {
                                                                Color.white.opacity(0.08)
                                                            }
                                                            .frame(width: 384, height: 216)
                                                            .clipped()

                                                            LinearGradient(
                                                                colors: [.clear, .black.opacity(0.35), .black.opacity(0.92)],
                                                                startPoint: .top,
                                                                endPoint: .bottom
                                                            )

                                                            VStack(alignment: .leading, spacing: 6) {
                                                                Text("+\(alert.newCount) \(t("NEW EPISODE"))")
                                                                    .font(.system(size: 17, weight: .heavy, design: .rounded))
                                                                    .foregroundStyle(.black)
                                                                    .padding(.horizontal, 10)
                                                                    .padding(.vertical, 4)
                                                                    .background(Color.green, in: Capsule())
                                                                Text(TopShelfEntry.cleanDisplayTitle(alert.seriesName))
                                                                    .font(.system(size: 28, weight: .bold, design: .rounded))
                                                                    .foregroundStyle(.white)
                                                                    .lineLimit(1)
                                                                Text("\(alert.latestEpisodeCount) \(t("Episodes"))")
                                                                    .font(.system(size: 19, weight: .semibold))
                                                                    .foregroundStyle(.white.opacity(0.75))
                                                            }
                                                            .padding(16)
                                                        }
                                                        .frame(width: 384, height: 216)
                                                        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                                                    }
                                                    .buttonStyle(OzCardButtonStyle(cornerRadius: 20, focusScale: 1.04))
                                                    .focused($focusedHomeTarget, equals: .recommendation("newep-\(alert.seriesID)"))
                                                    .id("newep-\(alert.seriesID)")
                                                }
                                            }

                                            ForEach(continueEntries.prefix(16)) { entry in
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
                                            rowProxy.scrollTo(entryID, anchor: .center)
                                        } else if case let .recommendation(key) = lastFocusedHomeTarget, key.hasPrefix("newep-") {
                                            rowProxy.scrollTo(key, anchor: .center)
                                        }
                                    }
                                }
                            }
                            .id("shelf-cw")
                            .focusSection()
                        }

                        // 2. Recent & Favourite Channels (unified Recently Played + Favourite Live, zero duplicates)
                        if !liveNow.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .firstTextBaseline) {
                                    Label(t("Recent & Favourite Channels"), systemImage: "tv")
                                        .font(.system(size: 36, weight: .bold, design: .rounded))
                                    Spacer()
                                }

                                ScrollViewReader { rowProxy in
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        LazyHStack(spacing: 20) {
                                            ForEach(liveNow) { channel in
                                                let fav = userStore.isFavourite(channel, in: .live)
                                                let catSubtitle = store.categoryName(for: channel, in: .live) ?? t("Live TV")
                                                Button {
                                                    lastFocusedHomeTarget = .recentLive(channel.id)
                                                    select(channel, in: .live, queue: liveNow)
                                                } label: {
                                                    HStack(spacing: 14) {
                                                        ZStack {
                                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                                .fill(Color.white.opacity(0.08))
                                                            OzResilientImage(urls: [channel.artwork], contentMode: .fit) {
                                                                Image(systemName: "dot.radiowaves.left.and.right")
                                                                    .font(.system(size: 30))
                                                                    .foregroundStyle(activeTheme.accent)
                                                            }
                                                            .padding(8)
                                                        }
                                                        .frame(width: 82, height: 58)

                                                        VStack(alignment: .leading, spacing: 4) {
                                                            Text(channel.name)
                                                                .font(.system(size: 25, weight: .bold, design: .rounded))
                                                                .foregroundStyle(.white)
                                                                .lineLimit(1)
                                                            Text(catSubtitle)
                                                                .font(.system(size: 19, weight: .medium))
                                                                .foregroundStyle(.white.opacity(0.6))
                                                                .lineLimit(1)
                                                        }
                                                        .frame(maxWidth: .infinity, alignment: .leading)

                                                        if fav {
                                                            Image(systemName: "bookmark.fill")
                                                                .font(.system(size: 21, weight: .bold))
                                                                .foregroundStyle(activeTheme.accent)
                                                        }
                                                    }
                                                    .padding(.horizontal, 16)
                                                    .padding(.vertical, 14)
                                                    .frame(width: 396, alignment: .leading)
                                                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                                                }
                                                .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.04, fillOnFocus: true))
                                                .focused($focusedHomeTarget, equals: .recentLive(channel.id))
                                                .id(channel.id)
                                                .contextMenu {
                                                    Button {
                                                        toggleFavourite(channel, in: .live)
                                                    } label: {
                                                        Label(fav ? t("Remove from My List") : t("Add to My List"), systemImage: fav ? "bookmark.slash" : "bookmark")
                                                    }
                                                }
                                            }
                                        }
                                        .padding(.vertical, 20)
                                        .padding(.horizontal, 18)
                                    }
                                    .scrollClipDisabled()
                                    .onAppear {
                                        if case let .recentLive(chID) = lastFocusedHomeTarget {
                                            rowProxy.scrollTo(chID, anchor: .center)
                                        }
                                    }
                                }
                            }
                            .id("shelf-live")
                            .focusSection()
                        }

                        // 3. My List (merged Watch Later + non-live Favourites, excluding items already in Up Next)
                        if !myListEntries.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .firstTextBaseline) {
                                    Label(t("My List"), systemImage: "bookmark.fill")
                                        .font(.system(size: 36, weight: .bold, design: .rounded))
                                    Spacer()
                                    Text(tf(myListEntries.count == 1 ? "{1} title" : "{1} titles", myListEntries.count.formatted()))
                                        .font(.system(size: 25, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.65))
                                }

                                ScrollViewReader { rowProxy in
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        LazyHStack(spacing: 24) {
                                            ForEach(myListEntries.prefix(20)) { entry in
                                                let sectionQueue = myListEntries.filter { $0.section == entry.section }.map(\.item)
                                                Button {
                                                    lastFocusedHomeTarget = .favourite(entry.id)
                                                    selectFavourite(entry, queue: sectionQueue)
                                                } label: {
                                                    StreamCard(
                                                        item: entry.item,
                                                        section: entry.section,
                                                        isFavourite: true,
                                                        progress: userStore.historyEntry(for: entry.item.id, in: entry.section)?.progress,
                                                        downloadProgress: downloadManager.activeJob(section: entry.section, itemID: entry.item.id)?.progress,
                                                        isDownloaded: downloadManager.isDownloaded(section: entry.section, itemID: entry.item.id),
                                                        posterHeight: 330
                                                    )
                                                    .frame(width: 220)
                                                }
                                                .buttonStyle(OzCardButtonStyle(cornerRadius: 16, focusScale: 1.07, fillOnFocus: false))
                                                .focused($focusedHomeTarget, equals: .favourite(entry.id))
                                                .id(entry.id)
                                                .contextMenu {
                                                    Button(role: .destructive) {
                                                        toggleFavourite(entry.item, in: entry.section)
                                                    } label: {
                                                        Label(t("Remove from My List"), systemImage: "bookmark.slash")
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
                                    .onAppear {
                                        if case let .favourite(entryID) = lastFocusedHomeTarget {
                                            rowProxy.scrollTo(entryID, anchor: .center)
                                        }
                                    }
                                }
                            }
                            .id("shelf-mylist")
                            .focusSection()
                        }

                        // 4. Downloads
                        if downloadManager.hasAnyItems {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .center) {
                                    Label(t("Downloads"), systemImage: "arrow.down.circle.fill")
                                        .font(.system(size: 36, weight: .bold, design: .rounded))
                                    if downloadManager.totalStorageBytes > 0 {
                                        Text(downloadManager.formattedTotalStorage)
                                            .font(.system(size: 24, weight: .semibold, design: .rounded))
                                            .foregroundStyle(activeTheme.accent)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 5)
                                            .background(activeTheme.accent.opacity(0.16), in: Capsule())
                                    }
                                    Spacer()
                                    Button(t("Downloads")) {
                                        showingDownloads = true
                                    }
                                    .font(.system(size: 25, weight: .semibold))
                                    .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 12, horizontalPadding: 18, verticalPadding: 8))
                                }

                                ScrollViewReader { rowProxy in
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        LazyHStack(spacing: 24) {
                                            ForEach(downloadManager.activeJobs) { job in
                                                let statusLabel: String = switch job.state {
                                                case .queued: t("Queued")
                                                case .downloading: "\(t("Downloading")) \(Int(job.progress * 100))%"
                                                case .paused: "\(t("Paused")) · \(Int(job.progress * 100))%"
                                                case .failed: t("Download Failed")
                                                }
                                                Button {
                                                    showingDownloads = true
                                                } label: {
                                                    StreamCard(
                                                        item: job.parentSeries ?? job.item,
                                                        section: job.section,
                                                        isFavourite: false,
                                                        progress: nil,
                                                        downloadProgress: job.progress,
                                                        statusSubtitle: statusLabel,
                                                        statusColor: job.state == .paused ? .orange : activeTheme.accent,
                                                        posterHeight: 330
                                                    )
                                                    .frame(width: 220)
                                                }
                                                .buttonStyle(OzCardButtonStyle(cornerRadius: 16, focusScale: 1.07, fillOnFocus: false))
                                                .focused($focusedHomeTarget, equals: .downloadItem("job-\(job.id)"))
                                                .id("job-\(job.id)")
                                            }

                                            ForEach(downloadManager.downloads) { entry in
                                                Button {
                                                    lastFocusedHomeTarget = .downloadItem(entry.id)
                                                    playDownloadedItem(entry)
                                                } label: {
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
                                                        isDownloaded: true,
                                                        statusSubtitle: "\(t("Offline")) · \(entry.formattedSize)",
                                                        statusColor: .green,
                                                        posterHeight: 330
                                                    )
                                                    .frame(width: 220)
                                                }
                                                .buttonStyle(OzCardButtonStyle(cornerRadius: 16, focusScale: 1.07, fillOnFocus: false))
                                                .focused($focusedHomeTarget, equals: .downloadItem(entry.id))
                                                .id(entry.id)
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
                                    .onAppear {
                                        if case let .downloadItem(dlID) = lastFocusedHomeTarget {
                                            rowProxy.scrollTo(dlID, anchor: .center)
                                        }
                                    }
                                }
                            }
                            .id("shelf-dl")
                            .focusSection()
                        }

                        // 5. New Movies (trust-gated on genuine Xtream date-added timestamps)
                        if !newMovies.isEmpty {
                            homeFreshShelf(
                                title: t("New Movies"),
                                icon: "film",
                                shelfID: "shelf-new-movies",
                                section: .movies,
                                items: newMovies
                            )
                        }

                        // 6. New Series (trust-gated on genuine Xtream date-added timestamps)
                        if !newSeries.isEmpty {
                            homeFreshShelf(
                                title: t("New Series"),
                                icon: "tv",
                                shelfID: "shelf-new-series",
                                section: .series,
                                items: newSeries
                            )
                        }
                    }
                    .padding(.horizontal, 44)
                    .padding(.top, 10)
                    .padding(.bottom, 48)
                }
                .onAppear {
                    let shouldFocus = !keepFocusInNavBar
                    let savedTarget = lastFocusedHomeTarget
                    let promotedToTopResume: Bool = if case let .continueWatching(id) = savedTarget {
                        id == topResume?.id
                    } else {
                        false
                    }
                    let allowQuickStart = hasAnyActivity || !store.isLoading
                    homeFocusRestoreTask?.cancel()
                    homeFocusRestoreTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(60))
                        guard !Task.isCancelled else { return }
                        if promotedToTopResume {
                            verticalProxy.scrollTo("shelf-cw", anchor: .top)
                            try? await Task.sleep(for: .milliseconds(55))
                            guard !Task.isCancelled else { return }
                            if shouldFocus { focusedHomeQuickStart = true }
                        } else if let target = savedTarget {
                            verticalProxy.scrollTo(homeShelfID(for: target), anchor: .center)
                            try? await Task.sleep(for: .milliseconds(60))
                            guard !Task.isCancelled else { return }
                            if shouldFocus {
                                focusedHomeTarget = target
                                try? await Task.sleep(for: .milliseconds(120))
                                guard !Task.isCancelled else { return }
                                if focusedHomeTarget != target {
                                    verticalProxy.scrollTo(homeShelfID(for: target), anchor: .center)
                                    focusedHomeTarget = target
                                    try? await Task.sleep(for: .milliseconds(80))
                                    guard !Task.isCancelled else { return }
                                    if focusedHomeTarget == nil && allowQuickStart {
                                        lastFocusedHomeTarget = nil
                                        focusedHomeQuickStart = true
                                    }
                                }
                            }
                        } else if shouldFocus && allowQuickStart {
                            focusedHomeQuickStart = true
                        }
                    }
                }
                .onChange(of: contentFocusTrigger) { _, _ in
                    guard selectedSection == nil, !showingMyStuff, !showingFavourites, !showingDownloads, !showingWatchHistory, !showingDiscover else { return }
                    let savedTarget = lastFocusedHomeTarget
                    let promotedToTopResume: Bool = if case let .continueWatching(id) = savedTarget {
                        id == topResume?.id
                    } else {
                        false
                    }
                    homeFocusRestoreTask?.cancel()
                    homeFocusRestoreTask = Task { @MainActor in
                        if promotedToTopResume {
                            verticalProxy.scrollTo("shelf-cw", anchor: .top)
                            try? await Task.sleep(for: .milliseconds(55))
                            guard !Task.isCancelled else { return }
                            focusedHomeQuickStart = true
                        } else if let target = savedTarget {
                            verticalProxy.scrollTo(homeShelfID(for: target), anchor: .center)
                            try? await Task.sleep(for: .milliseconds(55))
                            guard !Task.isCancelled else { return }
                            focusedHomeTarget = target
                            try? await Task.sleep(for: .milliseconds(120))
                            guard !Task.isCancelled else { return }
                            if focusedHomeTarget == nil {
                                lastFocusedHomeTarget = nil
                                focusedHomeQuickStart = true
                            }
                        } else {
                            focusedHomeQuickStart = true
                        }
                    }
                }
                .onDisappear {
                    homeFocusRestoreTask?.cancel()
                }
            }
            .focusSection()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .focusSection()
        .onChange(of: focusedHomeTarget) { _, newValue in
            guard let newValue else { return }
            if isSettlingLaunchNavFocus || showsLaunchSplash {
                navFocusTrigger &+= 1
                return
            }
            keepFocusInNavBar = false
            lastFocusedHomeTarget = newValue
        }
    }

    private func homeFreshShelf(
        title: String,
        icon: String,
        shelfID: String,
        section: LibrarySection,
        items: [StreamItem]
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Label(title, systemImage: icon)
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                Spacer()
                Text(tf("{1} titles", items.count.formatted()))
                    .font(.system(size: 25, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
            }

            ScrollViewReader { rowProxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 24) {
                        ForEach(items) { item in
                            let target: HomeFocusTarget = section == .movies ? .newMovie(item.id) : .newSeries(item.id)
                            let fav = userStore.isFavourite(item, in: section)
                            Button {
                                lastFocusedHomeTarget = target
                                select(item, in: section, queue: items)
                            } label: {
                                StreamCard(
                                    item: item,
                                    section: section,
                                    isFavourite: fav,
                                    progress: userStore.historyEntry(for: item.id, in: section)?.progress,
                                    downloadProgress: downloadManager.activeJob(section: section, itemID: item.id)?.progress,
                                    isDownloaded: downloadManager.isDownloaded(section: section, itemID: item.id),
                                    posterHeight: 330
                                )
                                .frame(width: 220)
                            }
                            .buttonStyle(OzCardButtonStyle(cornerRadius: 16, focusScale: 1.07, fillOnFocus: false))
                            .focused($focusedHomeTarget, equals: target)
                            .id(item.id)
                            .contextMenu {
                                Button {
                                    toggleFavourite(item, in: section)
                                } label: {
                                    Label(fav ? t("Remove from My List") : t("Add to My List"), systemImage: fav ? "bookmark.slash" : "bookmark")
                                }
                                if section == .movies && !downloadManager.isDownloaded(section: .movies, itemID: item.id) {
                                    Button {
                                        startDownload(item, in: .movies)
                                    } label: {
                                        Label(t("Download"), systemImage: "arrow.down.circle")
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 22)
                    .padding(.horizontal, 18)
                }
                .scrollClipDisabled()
                .onAppear {
                    if section == .movies, case let .newMovie(id) = lastFocusedHomeTarget {
                        rowProxy.scrollTo(id, anchor: .center)
                    } else if section == .series, case let .newSeries(id) = lastFocusedHomeTarget {
                        rowProxy.scrollTo(id, anchor: .center)
                    }
                }
            }
        }
        .id(shelfID)
        .focusSection()
    }

    private func homeQuickStart(resume: WatchHistoryEntry?) -> some View {
        HStack(spacing: 22) {
            if let resume {
                OzResilientImage(
                    urls: [resume.item.backdrop, resume.item.artwork],
                    contentMode: .fill,
                    fallbackTitle: resume.item.name,
                    allowIMDbRescue: resume.section != .live
                ) {
                    Image(systemName: resume.section.icon)
                        .font(.system(size: 44))
                        .foregroundStyle(activeTheme.accent)
                }
                .frame(width: 210, height: 118)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 6) {
                    if resume.section == .series, let alert = userStore.newEpisodeAlert(for: resume.item.id) {
                        Text("+\(alert.newCount) \(t("NEW EPISODE"))")
                            .font(.system(size: 17, weight: .heavy, design: .rounded))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.green, in: Capsule())
                    }
                    Text(resume.item.name)
                        .font(.system(size: 33, weight: .bold, design: .rounded))
                        .lineLimit(1)
                    Text(resume.subtitle)
                        .font(.system(size: 23, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else {
                Text(t("Your Home is Ready"))
                    .font(.system(size: 33, weight: .bold, design: .rounded))
                    .lineLimit(1)
            }
            Spacer(minLength: 10)
            Button {
                if let resume {
                    lastFocusedHomeTarget = nil
                    resumeHistoryEntry(resume)
                } else {
                    handleSidebarSelection(.liveTV)
                    keepFocusInNavBar = false
                }
            } label: {
                Label(t(resume == nil ? "Watch Live" : "Resume"), systemImage: "play.fill")
                    .font(.system(size: 25, weight: .bold))
            }
            .buttonStyle(OzButtonStyle(variant: .primary))
            .focused($focusedHomeQuickStart)
            .accessibilityIdentifier("home.quickStart.button")
            .onChange(of: focusedHomeQuickStart) { _, isFocused in
                guard isFocused else { return }
                if isSettlingLaunchNavFocus || showsLaunchSplash {
                    focusedHomeQuickStart = false
                    navFocusTrigger &+= 1
                } else {
                    keepFocusInNavBar = false
                }
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
        .frame(minHeight: 128)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 22))
        .padding(.horizontal, 56)
        .focusSection()
    }

    /// Opt-in Smart Recommendations page (shown only when `appSettings.showSmartRecommendations` is enabled).
    private var discoverScreen: some View {
        let pickedRecs = userStore.recommendations.pickedForYou
        let becauseRecs = userStore.recommendations.becauseYouWatched
        let homeTopTen = store.topTen(
            hiddenCategoryKeys: userStore.hiddenCategoryKeys,
            kidsMode: userStore.activeProfile.isKids,
            tasteProfile: userStore.tasteProfile
        )
        let hubs = store.smartHubs(
            hiddenCategoryKeys: userStore.hiddenCategoryKeys,
            kidsMode: userStore.activeProfile.isKids,
            tasteProfile: userStore.tasteProfile
        )
        let editorialShelves = store.editorialShelves(
            hiddenCategoryKeys: userStore.hiddenCategoryKeys,
            kidsMode: userStore.activeProfile.isKids,
            tasteProfile: userStore.tasteProfile
        )
        let isCurating = store.isLoading
            || userStore.isRefreshingRecommendations
            || store.isDiscoveryLoading(
                sections: [.movies, .series],
                hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                kidsMode: userStore.activeProfile.isKids,
                tasteProfile: userStore.tasteProfile
            )
        let hasDiscoverContent = !pickedRecs.isEmpty
            || !becauseRecs.isEmpty
            || !homeTopTen.isEmpty
            || !hubs.isEmpty
            || !editorialShelves.isEmpty
        let showDiscoverLoading = (!discoverHasLoadedOnce && isCurating) || (isCurating && !hasDiscoverContent)
        let validFocusedDiscoverStage: FocusedStageItem? = {
            guard let stage = focusedStageItem else { return nil }
            let matchesPicked = pickedRecs.contains { $0.section == stage.section && $0.item.id == stage.item.id }
            let matchesBecause = becauseRecs.contains { $0.section == stage.section && $0.item.id == stage.item.id }
            let matchesTopTen = homeTopTen.contains { $0.section == stage.section && $0.item.id == stage.item.id }
            let matchesEditorial = editorialShelves.prefix(3).contains { shelf in
                shelf.items.contains { $0.section == stage.section && $0.item.id == stage.item.id }
            }
            return (matchesPicked || matchesBecause || matchesTopTen || matchesEditorial) ? stage : nil
        }()

        return VStack(spacing: 0) {
            if showDiscoverLoading {
                VStack(spacing: 22) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 56, weight: .semibold))
                        .foregroundStyle(activeTheme.accent)

                    Text(t("Discover"))
                        .font(.system(size: 42, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)

                    HStack(spacing: 16) {
                        ProgressView()
                            .scaleEffect(1.2)
                            .tint(activeTheme.accent)
                        Text(store.isLoading ? t("Loading your library…") : t("Curating your picks…"))
                            .font(.system(size: 28, weight: .semibold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.84))
                    }
                }
                .padding(.horizontal, 52)
                .padding(.vertical, 42)
                .background(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                        .overlay(
                            RoundedRectangle(cornerRadius: 28, style: .continuous)
                                .stroke(Color.white.opacity(0.10), lineWidth: 1)
                        )
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("discover.loading")
            } else if !hasDiscoverContent {
                VStack(spacing: 20) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 54, weight: .semibold))
                        .foregroundStyle(activeTheme.accent.opacity(0.85))
                    Text(t("Discover"))
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Button {
                        showingTasteOnboarding = true
                    } label: {
                        Label(t("Taste Studio"), systemImage: "wand.and.stars")
                            .font(.system(size: 25, weight: .bold, design: .rounded))
                    }
                    .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 14, horizontalPadding: 24, verticalPadding: 12))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                TVLivingFocusStage(
                    focused: validFocusedDiscoverStage ?? defaultDiscoverStageItem(
                        pickedRecs: pickedRecs,
                        homeTopTen: homeTopTen,
                        editorialShelves: editorialShelves
                    ),
                    store: store,
                    credentials: credentials,
                    tasteProfile: userStore.tasteProfile,
                    compact: false,
                    showMatchBadge: true,
                    ambientColor: $ambientStageColor
                )

                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 22) {
                        HStack {
                            Label(t("Discover"), systemImage: "sparkles")
                                .font(.system(size: 38, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                            Spacer()
                            Button {
                                showingTasteOnboarding = true
                            } label: {
                                Label(t("Taste Studio"), systemImage: "wand.and.stars")
                                    .font(.system(size: 25, weight: .bold, design: .rounded))
                            }
                            .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 10))
                            .accessibilityIdentifier("discover.tasteStudio")
                        }
                        .focusSection()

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

                    if !homeTopTen.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(t("Top 10 in Your Library"))
                                .font(.system(size: 36, weight: .bold, design: .rounded))
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 26) {
                                    ForEach(homeTopTen) { entry in
                                        let focusKey = "top10-\(entry.section.id)-\(entry.item.id)"
                                        let sameSecQueue = homeTopTen.filter { $0.section == entry.section }.map(\.item)
                                        Button {
                                            select(entry.item, in: entry.section, queue: sameSecQueue)
                                        } label: {
                                            TVTopTenCard(
                                                entry: entry,
                                                isFavourite: userStore.isFavourite(entry.item, in: entry.section)
                                            )
                                        }
                                        .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05))
                                        .focused($focusedHomeTarget, equals: .recommendation(focusKey))
                                        .contextMenu {
                                            Button {
                                                markAlreadyWatched(entry.item, in: entry.section)
                                            } label: {
                                                Label(t("Already Watched"), systemImage: "checkmark.circle")
                                            }
                                            Button(role: .destructive) {
                                                dismissRecommendation(entry.item, in: entry.section)
                                            } label: {
                                                Label(t("Not Interested"), systemImage: "eye.slash")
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

                    if !hubs.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(t("Browse by Hub"))
                                .font(.system(size: 36, weight: .bold, design: .rounded))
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

                    ForEach(editorialShelves.prefix(3)) { shelf in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Label(t(shelf.title), systemImage: shelf.icon)
                                    .font(.system(size: 36, weight: .bold, design: .rounded))
                                if let sub = shelf.subtitle {
                                    Text(t(sub))
                                        .font(.system(size: 24, weight: .medium))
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
                                        .contextMenu {
                                            Button {
                                                markAlreadyWatched(pair.item, in: pair.section)
                                            } label: {
                                                Label(t("Already Watched"), systemImage: "checkmark.circle")
                                            }
                                            Button(role: .destructive) {
                                                dismissRecommendation(pair.item, in: pair.section)
                                            } label: {
                                                Label(t("Not Interested"), systemImage: "eye.slash")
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
            .accessibilityIdentifier("discover.content")
            }
        }
        .focusSection()
        .onChange(of: focusedHomeTarget) { _, newValue in
            guard let newValue else { return }
            keepFocusInNavBar = false
            lastFocusedDiscoverTarget = newValue
            stageFocusDebounceTask?.cancel()
            stageFocusDebounceTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(110))
                guard !Task.isCancelled else { return }
                updateFocusedStage(for: newValue)
            }
        }
        .onChange(of: isCurating) { _, curating in
            if !curating {
                discoverHasLoadedOnce = true
            }
        }
        .onChange(of: store.isLoading) { _, loading in
            if !loading && userStore.recommendations.pickedForYou.isEmpty {
                userStore.refreshRecommendations(store: store, settings: userStore.effectiveSettingsForProfile(appSettings), force: true)
            }
        }
        .onChange(of: "\(userStore.activeProfile.id)|\(userStore.activeProviderScopeKey)") { _, _ in
            focusedStageItem = nil
            lastFocusedDiscoverTarget = nil
            discoverHasLoadedOnce = false
        }
        .onAppear {
            if !isCurating {
                discoverHasLoadedOnce = true
            }
            if userStore.recommendations.pickedForYou.isEmpty && !store.isLoading {
                userStore.refreshRecommendations(store: store, settings: userStore.effectiveSettingsForProfile(appSettings), force: true)
            }
        }
    }

    private func defaultDiscoverStageItem(
        pickedRecs: [RecommendationItem],
        homeTopTen: [TopTenEntry],
        editorialShelves: [EditorialShelf]
    ) -> FocusedStageItem? {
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
        if let entry = homeTopTen.first {
            return FocusedStageItem(
                section: entry.section,
                item: entry.item,
                subtitle: t("Top 10 in Your Library"),
                sourceCount: store.cachedVariantCount(for: entry.item, in: entry.section),
                hasNewEpisode: userStore.newEpisodeAlert(for: entry.item.id) != nil,
                progress: userStore.historyEntry(for: entry.item.id, in: entry.section)?.progress
            )
        }
        if let shelf = editorialShelves.first, let pair = shelf.items.first {
            return FocusedStageItem(
                section: pair.section,
                item: pair.item,
                subtitle: t(shelf.title),
                sourceCount: store.cachedVariantCount(for: pair.item, in: pair.section),
                hasNewEpisode: userStore.newEpisodeAlert(for: pair.item.id) != nil,
                progress: userStore.historyEntry(for: pair.item.id, in: pair.section)?.progress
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
        case .favourite(let entryID):
            if let entry = userStore.favourites.first(where: { $0.id == entryID }) {
                focusedStageItem = FocusedStageItem(
                    section: entry.section,
                    item: entry.item,
                    subtitle: t("My List"),
                    sourceCount: store.cachedVariantCount(for: entry.item, in: entry.section),
                    hasNewEpisode: userStore.newEpisodeAlert(for: entry.item.id) != nil,
                    progress: userStore.historyEntry(for: entry.item.id, in: entry.section)?.progress
                )
            }
        case .recentLive(let chID):
            if let ch = store.item(withID: chID, in: .live) {
                focusedStageItem = FocusedStageItem(
                    section: .live,
                    item: ch,
                    subtitle: store.categoryName(for: ch, in: .live) ?? t("Live TV"),
                    sourceCount: 1,
                    hasNewEpisode: false,
                    progress: nil
                )
            }
        case .newMovie(let itemID):
            if let item = store.item(withID: itemID, in: .movies) {
                focusedStageItem = FocusedStageItem(
                    section: .movies,
                    item: item,
                    subtitle: t("New Movies"),
                    sourceCount: store.cachedVariantCount(for: item, in: .movies),
                    hasNewEpisode: false,
                    progress: userStore.historyEntry(for: item.id, in: .movies)?.progress
                )
            }
        case .newSeries(let itemID):
            if let item = store.item(withID: itemID, in: .series) {
                focusedStageItem = FocusedStageItem(
                    section: .series,
                    item: item,
                    subtitle: t("New Series"),
                    sourceCount: store.cachedVariantCount(for: item, in: .series),
                    hasNewEpisode: userStore.newEpisodeAlert(for: item.id) != nil,
                    progress: userStore.historyEntry(for: item.id, in: .series)?.progress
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
            } else if key.hasPrefix("newep-") {
                let id = String(key.dropFirst("newep-".count))
                if let item = store.item(withID: id, in: .series) {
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
                   let item = store.item(withID: parts[1], in: sec) {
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
                    if let item = store.item(withID: itemID, in: sec) {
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

    private func myStuffShelfID(for focusID: String) -> String {
        if focusID.hasPrefix("ms-hist-") || focusID == "ms-history-all" { return "ms-shelf-history" }
        if focusID.hasPrefix("ms-list-") { return "ms-shelf-list" }
        if focusID.hasPrefix("ms-live-") { return "ms-shelf-live" }
        if focusID.hasPrefix("ms-dl-") { return "ms-shelf-downloads" }
        return "ms-shelf-header"
    }

    private var myStuffScreen: some View {
        let myListVODEntries = userStore.myListVOD
        let favLiveEntries = userStore.favouriteLiveChannels
        return ScrollViewReader { verticalProxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 32) {
                    HStack(spacing: 18) {
                        Text(t("My Stuff"))
                            .font(.system(size: 48, weight: .bold, design: .rounded))
                        Spacer()
                        Button {
                            lastFocusedMyStuffID = "header-mylist"
                            showingMyStuff = false
                            showingFavourites = true
                        } label: {
                            Label("\(t("My List")) (\(myListVODEntries.count))", systemImage: "bookmark.fill")
                                .font(.system(size: 26, weight: .semibold))
                        }
                        .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 11))
                        .focused($focusedMyStuffID, equals: "header-mylist")

                        Button {
                            lastFocusedMyStuffID = "header-downloads"
                            showingMyStuff = false
                            showingDownloads = true
                        } label: {
                            Label("\(t("Downloads")) (\(downloadManager.downloads.count))", systemImage: "arrow.down.circle.fill")
                                .font(.system(size: 26, weight: .semibold))
                        }
                        .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 11))
                        .focused($focusedMyStuffID, equals: "header-downloads")

                        Button {
                            lastFocusedMyStuffID = "header-history"
                            showingMyStuff = false
                            showingWatchHistory = true
                        } label: {
                            Label("\(t("Watch History")) (\(userStore.watchHistory.count))", systemImage: "clock.arrow.circlepath")
                                .font(.system(size: 26, weight: .semibold))
                        }
                        .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 11))
                        .focused($focusedMyStuffID, equals: "header-history")
                    }
                    .id("ms-shelf-header")
                    .focusSection()

                    if userStore.favourites.isEmpty && downloadManager.downloads.isEmpty && userStore.watchHistory.isEmpty {
                        ContentUnavailableView(
                            t("Your library is empty"),
                            systemImage: "bookmark.fill",
                            description: Text(t("Add titles to My List, watch shows, or download for offline playback to see them here."))
                        )
                        .frame(maxWidth: .infinity, minHeight: 420)
                    } else {
                        if !userStore.watchHistory.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .center, spacing: 16) {
                                    Label(t("Watch History"), systemImage: "clock.arrow.circlepath")
                                        .font(.system(size: 36, weight: .bold, design: .rounded))
                                    Spacer()
                                    Button(t("See All")) {
                                        lastFocusedMyStuffID = "ms-history-all"
                                        showingMyStuff = false
                                        showingWatchHistory = true
                                    }
                                    .font(.system(size: 25, weight: .semibold))
                                    .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 12, horizontalPadding: 18, verticalPadding: 8))
                                    .focused($focusedMyStuffID, equals: "ms-history-all")
                                }
                                ScrollViewReader { rowProxy in
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        LazyHStack(spacing: 24) {
                                            ForEach(userStore.watchHistory.prefix(16)) { entry in
                                                let available = canResume(entry)
                                                let focusID = "ms-hist-\(entry.id)"
                                                Button {
                                                    lastFocusedMyStuffID = focusID
                                                    resumeHistoryEntry(entry)
                                                } label: {
                                                    StreamCard(
                                                        item: entry.item,
                                                        section: entry.section,
                                                        isFavourite: userStore.isFavourite(entry.item, in: entry.section),
                                                        progress: entry.progress,
                                                        isUnavailable: !available,
                                                        statusSubtitle: available ? entry.subtitle : nil,
                                                        statusColor: entry.isCompleted ? .green : activeTheme.accent,
                                                        posterHeight: 330
                                                    )
                                                    .frame(width: 220)
                                                }
                                                .buttonStyle(OzCardButtonStyle(cornerRadius: 16, focusScale: 1.07, fillOnFocus: false))
                                                .focused($focusedMyStuffID, equals: focusID)
                                                .id(focusID)
                                                .contextMenu {
                                                    Button {
                                                        resumeHistoryEntry(entry)
                                                    } label: {
                                                        Label(t("Resume"), systemImage: "play.fill")
                                                    }
                                                    Button {
                                                        resumeHistoryEntry(entry, startFromBeginning: true)
                                                    } label: {
                                                        Label(t("Play from Beginning"), systemImage: "arrow.counterclockwise")
                                                    }
                                                    Button(role: .destructive) {
                                                        userStore.removeFromHistory(entry, playbackURLProvider: resolvePlaybackURL)
                                                    } label: {
                                                        Label(t("Remove from History"), systemImage: "trash")
                                                    }
                                                }
                                            }
                                        }
                                        .padding(.vertical, 22)
                                        .padding(.horizontal, 18)
                                    }
                                    .scrollClipDisabled()
                                    .onAppear {
                                        if let saved = lastFocusedMyStuffID, saved.hasPrefix("ms-hist-") {
                                            rowProxy.scrollTo(saved, anchor: .center)
                                        }
                                    }
                                }
                            }
                            .id("ms-shelf-history")
                            .focusSection()
                        }

                        if !myListVODEntries.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .firstTextBaseline) {
                                    Label(t("My List"), systemImage: "bookmark.fill")
                                        .font(.system(size: 36, weight: .bold, design: .rounded))
                                    Spacer()
                                    Text(tf(myListVODEntries.count == 1 ? "{1} title" : "{1} titles", myListVODEntries.count.formatted()))
                                        .font(.system(size: 25, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.65))
                                }
                                ScrollViewReader { rowProxy in
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        LazyHStack(spacing: 24) {
                                            ForEach(myListVODEntries.prefix(24)) { fav in
                                                let queue = myListVODEntries.filter { $0.section == fav.section }.map(\.item)
                                                let focusID = "ms-list-\(fav.id)"
                                                Button {
                                                    lastFocusedMyStuffID = focusID
                                                    selectFavourite(fav, queue: queue)
                                                } label: {
                                                    StreamCard(
                                                        item: fav.item,
                                                        section: fav.section,
                                                        isFavourite: true,
                                                        progress: userStore.historyEntry(for: fav.item.id, in: fav.section)?.progress,
                                                        isUnavailable: !store.isSavedItemAvailable(fav.item, in: fav.section, downloads: downloadManager),
                                                        posterHeight: 330
                                                    )
                                                    .frame(width: 220)
                                                }
                                                .buttonStyle(OzCardButtonStyle(cornerRadius: 16, focusScale: 1.07, fillOnFocus: false))
                                                .focused($focusedMyStuffID, equals: focusID)
                                                .id(focusID)
                                                .contextMenu {
                                                    Button(role: .destructive) {
                                                        toggleFavourite(fav.item, in: fav.section)
                                                    } label: {
                                                        Label(t("Remove from My List"), systemImage: "bookmark.slash")
                                                    }
                                                }
                                            }
                                        }
                                        .padding(.vertical, 22)
                                        .padding(.horizontal, 18)
                                    }
                                    .scrollClipDisabled()
                                    .onAppear {
                                        if let saved = lastFocusedMyStuffID, saved.hasPrefix("ms-list-") {
                                            rowProxy.scrollTo(saved, anchor: .center)
                                        }
                                    }
                                }
                            }
                            .id("ms-shelf-list")
                            .focusSection()
                        }

                        if !favLiveEntries.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(alignment: .firstTextBaseline) {
                                    Label(t("Live TV"), systemImage: "dot.radiowaves.left.and.right")
                                        .font(.system(size: 36, weight: .bold, design: .rounded))
                                    Spacer()
                                    Text("\(favLiveEntries.count)")
                                        .font(.system(size: 25, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.65))
                                }
                                ScrollViewReader { rowProxy in
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        LazyHStack(spacing: 24) {
                                            ForEach(favLiveEntries.prefix(24)) { fav in
                                                let queue = favLiveEntries.map(\.item)
                                                let focusID = "ms-live-\(fav.id)"
                                                Button {
                                                    lastFocusedMyStuffID = focusID
                                                    selectFavourite(fav, queue: queue)
                                                } label: {
                                                    StreamCard(
                                                        item: fav.item,
                                                        section: .live,
                                                        isFavourite: true,
                                                        isUnavailable: !store.containsCatalogItem(fav.item, in: .live),
                                                        posterHeight: 165
                                                    )
                                                    .frame(width: 280)
                                                }
                                                .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05, fillOnFocus: true))
                                                .focused($focusedMyStuffID, equals: focusID)
                                                .id(focusID)
                                                .contextMenu {
                                                    Button(role: .destructive) {
                                                        toggleFavourite(fav.item, in: .live)
                                                    } label: {
                                                        Label(t("Remove from Favourites"), systemImage: "heart.slash")
                                                    }
                                                }
                                            }
                                        }
                                        .padding(.vertical, 22)
                                        .padding(.horizontal, 18)
                                    }
                                    .scrollClipDisabled()
                                    .onAppear {
                                        if let saved = lastFocusedMyStuffID, saved.hasPrefix("ms-live-") {
                                            rowProxy.scrollTo(saved, anchor: .center)
                                        }
                                    }
                                }
                            }
                            .id("ms-shelf-live")
                            .focusSection()
                        }

                        if !downloadManager.downloads.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(t("Downloads")).font(.system(size: 36, weight: .bold, design: .rounded))
                                    Spacer()
                                    Text(downloadManager.formattedTotalStorage)
                                        .font(.system(size: 25, weight: .bold))
                                        .foregroundStyle(activeTheme.accent)
                                }
                                ScrollViewReader { rowProxy in
                                    ScrollView(.horizontal, showsIndicators: false) {
                                        LazyHStack(spacing: 24) {
                                            ForEach(downloadManager.downloads.prefix(16)) { entry in
                                                let focusID = "ms-dl-\(entry.id)"
                                                Button {
                                                    lastFocusedMyStuffID = focusID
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
                                                        statusSubtitle: "\(t("Offline")) · \(entry.formattedSize)",
                                                        statusColor: .green,
                                                        posterHeight: 330
                                                    )
                                                    .frame(width: 220)
                                                }
                                                .buttonStyle(OzCardButtonStyle(cornerRadius: 16, focusScale: 1.07, fillOnFocus: false))
                                                .focused($focusedMyStuffID, equals: focusID)
                                                .id(focusID)
                                            }
                                        }
                                        .padding(.vertical, 22)
                                        .padding(.horizontal, 18)
                                    }
                                    .scrollClipDisabled()
                                    .onAppear {
                                        if let saved = lastFocusedMyStuffID, saved.hasPrefix("ms-dl-") {
                                            rowProxy.scrollTo(saved, anchor: .center)
                                        }
                                    }
                                }
                            }
                            .id("ms-shelf-downloads")
                            .focusSection()
                        }
                    }
                }
                .padding(.horizontal, 44)
                .padding(.bottom, 32)
            }
            .onChange(of: focusedMyStuffID) { _, newID in
                guard let newID else { return }
                keepFocusInNavBar = false
                lastFocusedMyStuffID = newID
            }
            .onAppear {
                guard !keepFocusInNavBar else { return }
                let target = lastFocusedMyStuffID ?? "header-mylist"
                myStuffFocusRestoreTask?.cancel()
                myStuffFocusRestoreTask = Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(60))
                    guard !Task.isCancelled else { return }
                    verticalProxy.scrollTo(myStuffShelfID(for: target), anchor: .center)
                    try? await Task.sleep(for: .milliseconds(60))
                    guard !Task.isCancelled else { return }
                    focusedMyStuffID = target
                    try? await Task.sleep(for: .milliseconds(120))
                    guard !Task.isCancelled else { return }
                    if focusedMyStuffID != target {
                        focusedMyStuffID = target
                        try? await Task.sleep(for: .milliseconds(80))
                        guard !Task.isCancelled else { return }
                        if focusedMyStuffID == nil {
                            focusedMyStuffID = "header-mylist"
                        }
                    }
                }
            }
            .onChange(of: contentFocusTrigger) { _, _ in
                guard showingMyStuff else { return }
                let target = lastFocusedMyStuffID ?? "header-mylist"
                myStuffFocusRestoreTask?.cancel()
                myStuffFocusRestoreTask = Task { @MainActor in
                    verticalProxy.scrollTo(myStuffShelfID(for: target), anchor: .center)
                    try? await Task.sleep(for: .milliseconds(55))
                    guard !Task.isCancelled else { return }
                    focusedMyStuffID = target
                    try? await Task.sleep(for: .milliseconds(120))
                    guard !Task.isCancelled else { return }
                    if focusedMyStuffID == nil {
                        focusedMyStuffID = "header-mylist"
                    }
                }
            }
            .onDisappear {
                myStuffFocusRestoreTask?.cancel()
            }
        }
    }

    private var watchHistoryScreen: some View {
        let relativeFormatter: RelativeDateTimeFormatter = {
            let f = RelativeDateTimeFormatter()
            f.locale = Locale(identifier: activeLanguage.localeIdentifier)
            f.unitsStyle = .short
            return f
        }()
        return ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 26) {
                HStack(spacing: 18) {
                    Button {
                        showingWatchHistory = false
                        showingMyStuff = true
                    } label: {
                        Label(t("My Stuff"), systemImage: "chevron.left")
                            .font(.system(size: 28, weight: .semibold))
                    }
                    .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 14, horizontalPadding: 18, verticalPadding: 10))

                    Label(t("Watch History"), systemImage: "clock.arrow.circlepath")
                        .font(.system(size: 44, weight: .bold, design: .rounded))

                    Text("\(userStore.watchHistory.count)")
                        .font(.system(size: 25, weight: .bold, design: .rounded))
                        .foregroundStyle(activeTheme.accent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(activeTheme.accent.opacity(0.16), in: Capsule())

                    Spacer()

                    if !userStore.watchHistory.isEmpty {
                        Button {
                            confirmClearHistoryAlert = true
                        } label: {
                            Label(t("Clear All"), systemImage: "trash")
                                .font(.system(size: 26, weight: .semibold))
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 10))
                    }
                }
                .focusSection()

                if userStore.watchHistory.isEmpty {
                    ContentUnavailableView(
                        t("No Watch History"),
                        systemImage: "clock.arrow.circlepath",
                        description: Text(t("Movies and Series you watch will appear here so you can resume or clear them anytime."))
                    )
                    .frame(maxWidth: .infinity, minHeight: 440)
                } else {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: 24), count: 2),
                        spacing: 22
                    ) {
                        ForEach(userStore.watchHistory) { entry in
                            HStack(spacing: 14) {
                                Button {
                                    resumeHistoryEntry(entry)
                                } label: {
                                    HStack(spacing: 18) {
                                        OzResilientImage(
                                            urls: [entry.item.artwork, entry.item.backdrop],
                                            contentMode: .fill,
                                            fallbackTitle: entry.item.name,
                                            allowIMDbRescue: true
                                        ) {
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(Color.white.opacity(0.08))
                                                .overlay(
                                                    Image(systemName: entry.section.icon)
                                                        .font(.system(size: 32))
                                                        .foregroundStyle(activeTheme.accent)
                                                )
                                        }
                                        .frame(width: 82, height: 118)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                                        VStack(alignment: .leading, spacing: 6) {
                                            Text(TopShelfEntry.cleanDisplayTitle(entry.item.name))
                                                .font(.system(size: 29, weight: .bold, design: .rounded))
                                                .foregroundStyle(.white)
                                                .lineLimit(2)

                                            Text(canResume(entry) ? entry.subtitle : t("Unavailable"))
                                                .font(.system(size: 23, weight: .semibold))
                                                .foregroundStyle(entry.isCompleted ? .green : activeTheme.accent)
                                                .lineLimit(1)

                                            if let prog = entry.progress, prog > 0.02, !entry.isCompleted {
                                                ProgressView(value: prog)
                                                    .tint(activeTheme.accent)
                                                    .frame(maxWidth: 280)
                                            }

                                            Text(relativeFormatter.localizedString(for: entry.watchedAt, relativeTo: .now))
                                                .font(.system(size: 21, weight: .medium))
                                                .foregroundStyle(.white.opacity(0.55))
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .padding(14)
                                    .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                                }
                                .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.03, fillOnFocus: true))
                                .contextMenu {
                                    Button {
                                        resumeHistoryEntry(entry)
                                    } label: {
                                        Label(entry.isCompleted ? t("Watch Again") : t("Resume"), systemImage: "play.fill")
                                    }
                                    Button {
                                        resumeHistoryEntry(entry, startFromBeginning: true)
                                    } label: {
                                        Label(t("Play from Beginning"), systemImage: "arrow.counterclockwise")
                                    }
                                    Button(role: .destructive) {
                                        userStore.removeFromHistory(entry, playbackURLProvider: resolvePlaybackURL)
                                    } label: {
                                        Label(t("Remove from History"), systemImage: "trash")
                                    }
                                }

                                Button {
                                    userStore.removeFromHistory(entry, playbackURLProvider: resolvePlaybackURL)
                                } label: {
                                    Image(systemName: "trash.fill")
                                        .font(.system(size: 25, weight: .bold))
                                        .foregroundStyle(.red.opacity(0.9))
                                        .frame(width: 58, height: 118)
                                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                }
                                .buttonStyle(OzCardButtonStyle(cornerRadius: 16, focusScale: 1.06, fillOnFocus: true))
                                .accessibilityLabel(t("Remove from History"))
                            }
                        }
                    }
                    .focusSection()
                }
            }
            .padding(.horizontal, 44)
            .padding(.bottom, 48)
        }
        .alert(t("Clear Watch History?"), isPresented: $confirmClearHistoryAlert) {
            Button(t("Clear All"), role: .destructive) {
                userStore.clearHistory(playbackURLProvider: resolvePlaybackURL)
            }
            Button(t("Cancel"), role: .cancel) {}
        } message: {
            Text(t("This removes all saved movies and series progress from your watch history."))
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
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .lineLimit(1)
                Spacer()
                Text(tf(items.count == 1 ? "{1} title" : "{1} titles", items.count.formatted()))
                    .font(.system(size: 25, weight: .medium))
                    .foregroundStyle(.white.opacity(0.65))
            }

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 24) {
                    ForEach(items) { rec in
                        let focusKey = "\(keyPrefix)-\(rec.id)"
                        let favourited = userStore.isFavourite(rec.item, in: rec.section)
                        let sectionQueue = items.filter { $0.section == rec.section }.map(\.item)
                        Button {
                            lastFocusedDiscoverTarget = .recommendation(focusKey)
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
                                        .font(.system(size: 21, weight: .bold, design: .rounded))
                                        .foregroundStyle(activeTheme.accent)
                                        .lineLimit(1)
                                    if let rating = TopShelfEntry.formatRating(rec.item.rating) {
                                        Text("· ★ \(rating)")
                                            .font(.system(size: 21, weight: .semibold, design: .rounded))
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
                                    favourited ? t("Remove from My List") : t("Add to My List"),
                                    systemImage: favourited ? "bookmark.slash" : "bookmark"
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

    private var favouritesScreen: some View {
        let favouriteEntries = userStore.myListVOD

        return VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 18) {
                Button {
                    showingFavourites = false
                    showingMyStuff = true
                } label: {
                    Label(t("My Stuff"), systemImage: "chevron.left")
                        .font(.system(size: 32, weight: .semibold))
                }
                .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 12))

                Label(t("My List"), systemImage: "bookmark.fill")
                    .font(.system(size: 46, weight: .bold, design: .rounded))
                    .lineLimit(1)

                Spacer()

                Text(tf(favouriteEntries.count == 1 ? "{1} title" : "{1} titles", favouriteEntries.count.formatted()))
                    .font(.system(size: 31, weight: .medium))
                    .foregroundStyle(.white.opacity(0.72))
            }
            .focusSection()

            if favouriteEntries.isEmpty {
                ContentUnavailableView(
                    t("My List is empty"),
                    systemImage: "bookmark.fill",
                    description: Text(t("Tap Add to My List in the player or details view, or press and hold Select on any title."))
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
                                    .font(.system(size: 26, weight: .bold))
                            }
                            .buttonStyle(OzButtonStyle(variant: effectiveFavFilter == nil ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 10))

                            ForEach(LibrarySection.allCases) { sec in
                                let count = favouriteEntries.filter { $0.section == sec }.count
                                if count > 0 {
                                    Button {
                                        favouritesSectionFilter = sec
                                    } label: {
                                        Text("\(sec.localizedName(in: activeLanguage)) (\(count))")
                                            .font(.system(size: 26, weight: .semibold))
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
                                            .font(.system(size: 38, weight: .bold, design: .rounded))
                                        LazyVGrid(columns: columns(for: section), spacing: 22) {
                                            ForEach(sectionFavs) { fav in
                                                let queue = sectionFavs.map(\.item)
                                                Button {
                                                    lastFocusedFavouriteID = fav.id
                                                    selectFavourite(fav, queue: queue)
                                                } label: {
                                                    StreamCard(
                                                        item: fav.item,
                                                        section: fav.section,
                                                        isFavourite: true,
                                                        progress: userStore.historyEntry(for: fav.item.id, in: fav.section)?.progress,
                                                        isUnavailable: !store.isSavedItemAvailable(fav.item, in: fav.section, downloads: downloadManager)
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
                                                        Label(t("Remove from My List"), systemImage: "bookmark.slash")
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
                            keepFocusInNavBar = false
                            lastFocusedFavouriteID = newValue
                        }
                    }
                    .onAppear {
                        let target = lastFocusedFavouriteID ?? favouriteEntries.first?.id
                        guard let target else { return }
                        Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(60))
                            proxy.scrollTo(target, anchor: .center)
                            guard !keepFocusInNavBar else { return }
                            try? await Task.sleep(for: .milliseconds(60))
                            guard !keepFocusInNavBar else { return }
                            focusedFavouriteID = target
                            try? await Task.sleep(for: .milliseconds(120))
                            if !keepFocusInNavBar && focusedFavouriteID != target {
                                focusedFavouriteID = target
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 54)
        .padding(.bottom, 30)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var downloadsScreen: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 18) {
                Button {
                    showingDownloads = false
                    showingMyStuff = true
                } label: {
                    Label(t("My Stuff"), systemImage: "chevron.left")
                        .font(.system(size: 32, weight: .semibold))
                }
                .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 12))

                Text(t("Downloads"))
                    .font(.system(size: 46, weight: .bold, design: .rounded))
                    .lineLimit(1)

                if downloadManager.totalStorageBytes > 0 {
                    Text(downloadManager.formattedTotalStorage)
                        .font(.system(size: 25, weight: .bold, design: .rounded))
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
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 12))
                }
            }
            .focusSection()

            Text(t("Apple TV may clear cached downloads when storage is low."))
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(.white.opacity(0.55))

            if let notice = downloadManager.statusNotice {
                Text(t(notice))
                    .font(.system(size: 25, weight: .semibold))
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
                                    .font(.system(size: 36, weight: .bold, design: .rounded))
                                ForEach(downloadManager.activeJobs) { job in
                                    HStack(spacing: 20) {
                                        VStack(alignment: .leading, spacing: 8) {
                                            Text(job.displayTitle)
                                                .font(.system(size: 30, weight: .bold))
                                                .foregroundStyle(.white)
                                                .lineLimit(1)
                                            switch job.state {
                                            case .queued:
                                                Text(t("Queued"))
                                                    .font(.system(size: 24, weight: .medium))
                                                    .foregroundStyle(.white.opacity(0.65))
                                            case .downloading:
                                                VStack(alignment: .leading, spacing: 6) {
                                                    HStack(spacing: 12) {
                                                        ProgressView(value: job.progress)
                                                            .tint(activeTheme.accent)
                                                            .frame(maxWidth: 420)
                                                        Text("\(Int(job.progress * 100))%")
                                                            .font(.system(size: 24, weight: .bold, design: .rounded))
                                                            .monospacedDigit()
                                                            .foregroundStyle(activeTheme.accent)
                                                    }
                                                    if !job.formattedTransferStats.isEmpty {
                                                        Text(job.formattedTransferStats)
                                                            .font(.system(size: 22, weight: .medium, design: .rounded))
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
                                                            .font(.system(size: 24, weight: .bold, design: .rounded))
                                                            .monospacedDigit()
                                                            .foregroundStyle(.orange)
                                                    }
                                                    if !job.formattedTransferStats.isEmpty {
                                                        Text(job.formattedTransferStats)
                                                            .font(.system(size: 22, weight: .medium, design: .rounded))
                                                            .monospacedDigit()
                                                            .foregroundStyle(.white.opacity(0.58))
                                                    }
                                                }
                                            case .failed(let err):
                                                Text("\(t("Download Failed")): \(err)")
                                                    .font(.system(size: 24, weight: .medium))
                                                    .foregroundStyle(.orange)
                                                    .lineLimit(1)
                                            }
                                        }
                                        Spacer()
                                        if job.state == .downloading || job.state == .queued {
                                            Button(t("Pause")) {
                                                downloadManager.pauseDownload(id: job.id)
                                            }
                                            .font(.system(size: 26, weight: .bold))
                                            .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 12, horizontalPadding: 22, verticalPadding: 10))
                                        } else if job.state == .paused {
                                            Button(t("Resume")) {
                                                downloadManager.resumeDownload(id: job.id)
                                            }
                                            .font(.system(size: 26, weight: .bold))
                                            .buttonStyle(OzButtonStyle(variant: .primary, cornerRadius: 12, horizontalPadding: 22, verticalPadding: 10))
                                        } else if case .failed = job.state {
                                            Button(t("Retry")) {
                                                downloadManager.retryDownload(id: job.id)
                                            }
                                            .font(.system(size: 26, weight: .bold))
                                            .buttonStyle(OzButtonStyle(variant: .primary, cornerRadius: 12, horizontalPadding: 22, verticalPadding: 10))
                                        }
                                        Button(t("Cancel")) {
                                            downloadManager.cancelDownload(id: job.id)
                                        }
                                        .font(.system(size: 26, weight: .semibold))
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
                                            .font(.system(size: 36, weight: .bold, design: .rounded))
                                        Spacer()
                                        Text("\(grouped.movies.count)")
                                            .font(.system(size: 28, weight: .semibold))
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
                                                        .font(.system(size: 22, weight: .bold, design: .rounded))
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
                                            .font(.system(size: 36, weight: .bold, design: .rounded))
                                            .lineLimit(1)
                                        Text("\(seriesGroup.episodes.count) \(t("Episodes")) · \(seriesGroup.formattedSize)")
                                            .font(.system(size: 25, weight: .semibold, design: .rounded))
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
                                                .font(.system(size: 25, weight: .semibold))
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
                                                            .font(.system(size: 22, weight: .bold, design: .rounded))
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
        .padding(.bottom, 30)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct LibrarySearchField: View {
    @Binding var text: String
    let prompt: String
    var isFocused: FocusState<Bool>.Binding
    let onSubmit: () -> Void
    var onExit: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 29, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
            TextField(prompt, text: $text)
                .font(.system(size: 31, weight: .medium))
                .textFieldStyle(.plain)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused(isFocused)
                .onSubmit(onSubmit)
                .onExitCommand { onExit?() }
                .accessibilityLabel(prompt)
                .accessibilityIdentifier("library-search")
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 30))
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

struct OzButtonStyle: ButtonStyle {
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

private struct StreamCard: View {
    @Environment(\.isFocused) private var isFocused
    @Environment(\.ozTheme) private var theme
    @Environment(\.appLanguage) private var lang
    let item: StreamItem
    let section: LibrarySection
    var isFavourite = false
    var progress: Double? = nil
    var isWatched = false
    var downloadProgress: Double? = nil
    var isDownloaded = false
    var isUnavailable = false
    var statusSubtitle: String? = nil
    var statusColor: Color? = nil
    var posterHeight: CGFloat = 330

    private static let pageNavy = Color(red: 0.035, green: 0.045, blue: 0.075)

    @ViewBuilder
    var body: some View {
        if section == .live {
            VStack(spacing: 14) {
                artwork(size: 74)
                Text(item.name)
                    .font(.system(size: 33, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.80)
                    .frame(maxWidth: .infinity)
                if isUnavailable {
                    unavailableLabel
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 178)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
            .overlay(alignment: .topTrailing) {
                if isFavourite {
                    favouriteBadge
                        .padding(12)
                }
            }
        } else {
            let cleanTitle = TopShelfEntry.cleanDisplayTitle(item.name)
            let ratingText = TopShelfEntry.formatRating(item.rating)?
                .replacingOccurrences(of: "/ 10", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let yearText = item.releaseYear.map(String.init) ?? TopShelfEntry.inferReleaseYear(from: item.name).map(String.init)
            let metaLine = [yearText, ratingText].compactMap { $0 }.joined(separator: " · ")
            let is4K = TopShelfEntry.inferQualityTags(from: item.name).contains("4K")
            let showsBar = downloadProgress != nil || (progress != nil && (progress ?? 0) > 0.02 && (progress ?? 0) < WatchHistoryEntry.completionThreshold)
            let revealFooter = isFocused || isUnavailable

            ZStack(alignment: .bottomLeading) {
                OzResilientImage(
                    urls: [item.artwork, item.backdrop],
                    contentMode: .fill,
                    fallbackTitle: item.name,
                    allowIMDbRescue: section != .live
                ) {
                    ZStack(alignment: .bottomLeading) {
                        LinearGradient(
                            colors: [theme.primaryIdle, Self.pageNavy],
                            startPoint: .topTrailing,
                            endPoint: .bottomLeading
                        )
                        Image(systemName: section.icon)
                            .font(.system(size: 46, weight: .light))
                            .foregroundStyle(.white.opacity(0.35))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        Text(cleanTitle)
                            .font(.system(size: 21, weight: .bold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(2)
                            .padding(14)
                    }
                }

                // Pure art at rest with a whisper bottom fade; smooth navy dissolve + title reveal on focus
                LinearGradient(
                    stops: revealFooter
                        ? [
                            .init(color: .clear, location: 0.36),
                            .init(color: Self.pageNavy.opacity(0.68), location: 0.66),
                            .init(color: Self.pageNavy.opacity(0.96), location: 1.0)
                        ]
                        : [
                            .init(color: .clear, location: 0.72),
                            .init(color: Self.pageNavy.opacity(0.45), location: 1.0)
                        ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .animation(.easeOut(duration: 0.16), value: revealFooter)

                if revealFooter {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(cleanTitle)
                            .font(.system(size: 21, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .shadow(color: .black.opacity(0.6), radius: 4, y: 1)

                        if isUnavailable {
                            Text(L10n.t("Unavailable", language: lang))
                                .font(.system(size: 16, weight: .semibold, design: .rounded))
                                .foregroundStyle(.orange)
                                .lineLimit(1)
                        } else if let statusSubtitle, !statusSubtitle.isEmpty {
                            Text(statusSubtitle)
                                .font(.system(size: 16, weight: .semibold, design: .rounded))
                                .foregroundStyle(statusColor ?? theme.accent)
                                .lineLimit(1)
                        } else if !metaLine.isEmpty {
                            Text(metaLine)
                                .font(.system(size: 16, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.78))
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, showsBar ? 14 : 12)
                    .transition(.opacity)
                }

                if let downloadProgress {
                    GeometryReader { bar in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.18))
                            Rectangle()
                                .fill(theme.accent)
                                .frame(width: max(8, bar.size.width * min(max(downloadProgress, 0), 1)))
                        }
                    }
                    .frame(height: 4)
                } else if let progress, progress > 0.02, progress < WatchHistoryEntry.completionThreshold {
                    GeometryReader { bar in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.18))
                            Rectangle()
                                .fill(theme.accent)
                                .frame(width: max(8, bar.size.width * min(max(progress, 0), 1)))
                        }
                    }
                    .frame(height: 4)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: posterHeight)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
            )
            .overlay(alignment: .topLeading) {
                let showWatched = section != .live && (isWatched || (progress ?? 0) >= WatchHistoryEntry.completionThreshold)
                if let downloadProgress {
                    HStack(spacing: 6) {
                        ZStack {
                            Circle().stroke(.white.opacity(0.25), lineWidth: 2.5)
                            Circle()
                                .trim(from: 0, to: max(0.05, downloadProgress))
                                .stroke(theme.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        .frame(width: 16, height: 16)
                        Text("\(Int(downloadProgress * 100))%")
                            .font(.system(size: 16, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Self.pageNavy.opacity(0.78), in: Capsule())
                    .padding(10)
                } else if showWatched {
                    Label(L10n.t("Watched", language: lang), systemImage: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .heavy, design: .rounded))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.green.opacity(0.92), in: Capsule())
                        .padding(10)
                } else if isDownloaded {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.green)
                        .padding(7)
                        .background(Self.pageNavy.opacity(0.74), in: Circle())
                        .padding(10)
                } else if is4K {
                    Text("4K")
                        .font(.system(size: 15, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white.opacity(0.95))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Self.pageNavy.opacity(0.72), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                        .padding(10)
                }
            }
            .overlay(alignment: .topTrailing) {
                if isFavourite {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.pink)
                        .padding(7)
                        .background(Self.pageNavy.opacity(0.68), in: Circle())
                        .padding(10)
                }
            }
        }
    }

    private var unavailableLabel: some View {
        Text(L10n.t("Unavailable", language: lang))
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(.white.opacity(0.72))
    }

    private var favouriteBadge: some View {
        Image(systemName: "heart.fill")
            .font(.system(size: 25, weight: .bold))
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

private struct SeriesDetailsView: View {
    @Environment(\.appLanguage) private var lang
    @Environment(\.ozTheme) private var theme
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
    let downloadManager: DownloadManager
    let maxMovieRating: String
    let initialFocusedEpisodeID: String?
    let onEpisodeFocusChange: (String) -> Void
    let onToggleFavourite: (StreamItem) -> Void
    let onDownloadEpisode: (StreamItem, String?, StreamItem) -> Void
    let loadDetails: () async throws -> SeriesDetails
    let loadMediaInfo: (SeriesDetails?) async -> MediaInfoDetails
    let onBack: () -> Void
    var relatedItems: [StreamItem] = []
    var onSelectRelated: (StreamItem) -> Void = { _ in }
    var onSelectPerson: (InSightPerson) -> Void = { _ in }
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
                    contentMode: .fill,
                    maxPixelSize: 1280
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
                                .font(.system(size: 32, weight: .semibold))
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
                                .font(.system(size: 50, weight: .bold, design: .rounded))
                                .lineLimit(2)

                            HStack(spacing: 18) {
                                if let details {
                                    let saved = historyEntry?.episode.flatMap { details.episode(matching: $0) }
                                    let first = details.seasons.first.flatMap { details.episodes[$0]?.first }
                                    if let episode = saved ?? first {
                                        Button {
                                            onPlayEpisode(episode, details.seasonNumber(containing: episode.id), details.allEpisodes, resolvedSeries, false, isRestricted)
                                        } label: {
                                            Label(
                                                isRestricted
                                                    ? L10n.t("Restricted · Enter PIN to Play", language: lang)
                                                    : L10n.t(saved != nil && (historyEntry?.resumeSeconds ?? 0) > 0 ? "Resume" : "Play", language: lang),
                                                systemImage: isRestricted ? "lock.fill" : "play.fill"
                                            )
                                            .font(.system(size: 30, weight: .bold))
                                        }
                                        .buttonStyle(OzButtonStyle(variant: .primary, cornerRadius: 15, horizontalPadding: 24, verticalPadding: 14))
                                        .accessibilityHint(episode.episodeTitle())
                                    }
                                }

                                Button {
                                    onToggleFavourite(resolvedSeries)
                                } label: {
                                    Label(
                                        L10n.t(isFavourite ? "In My List" : "Add to My List", language: lang),
                                        systemImage: isFavourite ? "bookmark.fill" : "bookmark"
                                    )
                                    .font(.system(size: 30, weight: .semibold))
                                    .foregroundStyle(isFavourite ? theme.accent : .white)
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
                                    .font(.system(size: 30, weight: .semibold))
                                    .foregroundStyle(showingParentsGuide ? theme.accent : .white)
                                }
                                .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 15, horizontalPadding: 24, verticalPadding: 14))
                            }

                            if let mediaInfo {
                                MediaMetadataChipsBar(info: mediaInfo)
                            }

                            if let plot = mediaInfo?.plot ?? details?.info?.plot, !plot.isEmpty {
                                Text(plot)
                                    .font(.system(size: 27))
                                    .foregroundStyle(.white.opacity(0.82))
                                    .lineLimit(2)
                            }

                            if details == nil && errorMessage == nil {
                                ProgressView(L10n.t("Loading episodes…", language: lang))
                                    .font(.system(size: 31, weight: .medium))
                                    .tint(theme.accent)
                            }
                            if let errorMessage {
                                Text(errorMessage)
                                    .font(.system(size: 30, weight: .medium))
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
                                .font(.system(size: 40, weight: .bold, design: .rounded))
                            Spacer()
                            Text(L10n.format("{1} episodes", seasonEpisodes.count.formatted(), language: lang))
                                .font(.system(size: 31, weight: .medium))
                                .foregroundStyle(.white.opacity(0.70))
                        }

                        ScrollView(.horizontal) {
                            HStack(spacing: 16) {
                                ForEach(details.seasons, id: \.self) { season in
                                    Button(L10n.format("Season {1}", season, language: lang)) { selectedSeason = season }
                                        .font(.system(size: 31, weight: activeSeason == season ? .bold : .semibold))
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
                                                OzResilientImage(urls: [episode.artwork], contentMode: .fill) {
                                                    LinearGradient(
                                                        colors: [
                                                            Color(red: 0.10, green: 0.17, blue: 0.28),
                                                            Color(red: 0.06, green: 0.09, blue: 0.16)
                                                        ],
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    )
                                                }
                                                .frame(width: geo.size.width, height: geo.size.height)
                                                .clipped()
                                            }

                                            LinearGradient(
                                                colors: [.black.opacity(0.10), .black.opacity(0.45), .black.opacity(0.92)],
                                                startPoint: .top,
                                                endPoint: .bottom
                                            )

                                            VStack(alignment: .leading, spacing: 8) {
                                                HStack(spacing: 8) {
                                                    Text(String(format: "E%02d", number))
                                                        .font(.system(size: 22, weight: .heavy, design: .rounded))
                                                        .foregroundStyle(isCurrentEpisode ? .black : .white)
                                                        .padding(.horizontal, 10)
                                                        .padding(.vertical, 4)
                                                        .background(
                                                            isCurrentEpisode
                                                                ? theme.accent
                                                                : Color.white.opacity(0.20),
                                                            in: Capsule()
                                                        )
                                                    let isWatchedEp = historyEntry?.isEpisodeWatched(episode.id) == true
                                                    if isWatchedEp {
                                                        Label(L10n.t("Watched", language: lang), systemImage: "checkmark.circle.fill")
                                                            .font(.system(size: 18, weight: .heavy, design: .rounded))
                                                            .foregroundStyle(.black)
                                                            .padding(.horizontal, 9)
                                                            .padding(.vertical, 3)
                                                            .background(Color.green.opacity(0.92), in: Capsule())
                                                    } else if let epDLJob {
                                                        Text("\(Int(epDLJob.progress * 100))%")
                                                            .font(.system(size: 19, weight: .heavy, design: .rounded))
                                                            .monospacedDigit()
                                                            .foregroundStyle(.black)
                                                            .padding(.horizontal, 8)
                                                            .padding(.vertical, 3)
                                                            .background((epDLJob.state == .paused ? Color.orange : theme.accent).opacity(0.92), in: Capsule())
                                                    } else if epIsDownloaded {
                                                        Image(systemName: "arrow.down.circle.fill")
                                                            .font(.system(size: 23, weight: .bold))
                                                            .foregroundStyle(.green)
                                                    }
                                                    Spacer()
                                                    Image(systemName: isCurrentEpisode ? "play.circle.fill" : "play.circle")
                                                        .font(.system(size: 34, weight: .semibold))
                                                        .foregroundStyle(isCurrentEpisode ? theme.accent : .white.opacity(0.88))
                                                }

                                                Spacer(minLength: 0)

                                                Text(episode.episodeTitle(fallbackNumber: number))
                                                    .font(.system(size: 28, weight: .bold, design: .rounded))
                                                    .foregroundStyle(.white)
                                                    .multilineTextAlignment(.leading)
                                                    .lineLimit(2)
                                                    .minimumScaleFactor(0.82)

                                                if let epDLJob {
                                                    GeometryReader { bar in
                                                        ZStack(alignment: .leading) {
                                                            Capsule().fill(.white.opacity(0.24))
                                                            Capsule()
                                                                .fill(epDLJob.state == .paused ? Color.orange : theme.accent)
                                                                .frame(width: max(8, bar.size.width * min(max(epDLJob.progress, 0), 1)))
                                                        }
                                                    }
                                                    .frame(height: 5)
                                                } else if isCurrentEpisode, let progress = historyEntry?.progress, progress < WatchHistoryEntry.completionThreshold {
                                                    GeometryReader { bar in
                                                        ZStack(alignment: .leading) {
                                                            Capsule().fill(.white.opacity(0.24))
                                                            Capsule()
                                                                .fill(theme.accent)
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
                                                    isCurrentEpisode ? theme.accent.opacity(0.65) : Color.white.opacity(0.12),
                                                    lineWidth: isCurrentEpisode ? 2 : 1
                                                )
                                        )
                                    } else {
                                        VStack(alignment: .leading, spacing: 10) {
                                            HStack(spacing: 8) {
                                                Text(String(format: "E%02d", number))
                                                    .font(.system(size: 23, weight: .heavy, design: .rounded))
                                                    .foregroundStyle(isCurrentEpisode ? .black : .white)
                                                    .padding(.horizontal, 11)
                                                    .padding(.vertical, 4)
                                                    .background(
                                                        isCurrentEpisode
                                                            ? theme.accent
                                                            : Color.white.opacity(0.18),
                                                        in: Capsule()
                                                    )
                                                if historyEntry?.isEpisodeWatched(episode.id) == true {
                                                    Label(L10n.t("Watched", language: lang), systemImage: "checkmark.circle.fill")
                                                        .font(.system(size: 18, weight: .heavy, design: .rounded))
                                                        .foregroundStyle(.black)
                                                        .padding(.horizontal, 9)
                                                        .padding(.vertical, 3)
                                                        .background(Color.green.opacity(0.92), in: Capsule())
                                                }
                                                Spacer()
                                                Image(systemName: isCurrentEpisode ? "play.circle.fill" : "play.circle")
                                                    .font(.system(size: 32, weight: .semibold))
                                                    .foregroundStyle(isCurrentEpisode ? theme.accent : theme.accent.opacity(0.82))
                                            }

                                            Text(episode.episodeTitle(fallbackNumber: number))
                                                .font(.system(size: 26, weight: .semibold))
                                                .foregroundStyle(.white.opacity(0.94))
                                                .multilineTextAlignment(.leading)
                                                .lineLimit(2)
                                                .minimumScaleFactor(0.82)
                                                .frame(maxWidth: .infinity, alignment: .leading)

                                            if isCurrentEpisode, let progress = historyEntry?.progress, progress < WatchHistoryEntry.completionThreshold {
                                                GeometryReader { bar in
                                                    ZStack(alignment: .leading) {
                                                        Capsule().fill(.white.opacity(0.22))
                                                        Capsule()
                                                            .fill(theme.accent)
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
                                                    isCurrentEpisode ? theme.accent.opacity(0.65) : Color.white.opacity(0.11),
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
                                    if (historyEntry?.resumeSeconds(forEpisodeID: episode.id) ?? 0) > 0 {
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

                    let creditedPeople = InSightEngine.extractPeople(from: mediaInfo)
                    if !creditedPeople.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Cast & Crew")
                                .font(.system(size: 32, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 12) {
                                    ForEach(creditedPeople) { person in
                                        Button {
                                            onSelectPerson(person)
                                        } label: {
                                            HStack(spacing: 8) {
                                                Image(systemName: person.role == .director ? "megaphone.fill" : "person.fill")
                                                    .font(.system(size: 19, weight: .bold))
                                                    .foregroundStyle(theme.accent)
                                                VStack(alignment: .leading, spacing: 1) {
                                                    Text(person.name)
                                                        .font(.system(size: 23, weight: .bold, design: .rounded))
                                                        .foregroundStyle(.white)
                                                    Text(person.role.rawValue)
                                                        .font(.system(size: 17, weight: .semibold))
                                                        .foregroundStyle(.white.opacity(0.58))
                                                }
                                            }
                                            .padding(.horizontal, 18)
                                            .padding(.vertical, 10)
                                            .background(Color.white.opacity(0.09), in: Capsule())
                                        }
                                        .buttonStyle(OzPillButtonStyle())
                                    }
                                }
                                .padding(.vertical, 6)
                            }
                            .scrollClipDisabled()
                        }
                        .focusSection()
                    }

                    if !relatedItems.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("More Like This")
                                .font(.system(size: 34, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 22) {
                                    ForEach(relatedItems) { related in
                                        Button {
                                            onSelectRelated(related)
                                        } label: {
                                            StreamCard(item: related, section: .series, posterHeight: 285)
                                                .frame(width: 220)
                                        }
                                        .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05, fillOnFocus: true))
                                    }
                                }
                                .padding(.vertical, 18)
                                .padding(.horizontal, 10)
                            }
                            .scrollClipDisabled()
                        }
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
                    errorMessage = nil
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
                    } catch let failure as ProviderHTTPStatusError {
                        errorMessage = failure.episodeListMessage(language: lang)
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
            .font(.system(size: 25, weight: .bold, design: .rounded))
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
            if let country = info.country, !country.isEmpty {
                chip(country, tint: .white.opacity(0.82))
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
                .font(.system(size: 26, weight: .bold, design: .rounded))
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
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)

                Spacer()

                if let score = info?.parentsGuide?.safetyScore {
                    let badgeColor = safetyBadgeColor(for: score)
                    Text(L10n.format("Family Safety {1}/100", "\(score)", language: lang))
                        .font(.system(size: 24, weight: .heavy, design: .rounded))
                        .foregroundStyle(badgeColor)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(badgeColor.opacity(0.16), in: Capsule())
                }

                if let imdbID = info?.imdbID {
                    Text("IMDb · \(imdbID)")
                        .font(.system(size: 23, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.yellow.opacity(0.88))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.yellow.opacity(0.12), in: Capsule())
                }
            }

            if isLoading {
                Text(L10n.t("Checking certification and content advisories…", language: lang))
                    .font(.system(size: 28))
                    .foregroundStyle(.white.opacity(0.60))
            } else if let guide = info?.parentsGuide, guide.hasContent {
                if let watchFor = guide.watchFor {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 28))
                            .foregroundStyle(.orange)
                            .padding(.top, 2)
                        Text(watchFor)
                            .font(.system(size: 28, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.92))
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                if let safetySummary = guide.safetySummary {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.t("VIOLENCE, MATURE CONTENT & SAFETY", language: lang))
                            .font(.system(size: 21, weight: .heavy, design: .rounded))
                            .tracking(lang.isRTL ? 0 : 1.1)
                            .foregroundStyle(.cyan)
                        Text(safetySummary)
                            .font(.system(size: 28))
                            .foregroundStyle(.white.opacity(0.84))
                    }
                }

                if let themesSummary = guide.themesSummary {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(L10n.t("THEMES & TONE", language: lang))
                            .font(.system(size: 21, weight: .heavy, design: .rounded))
                            .tracking(lang.isRTL ? 0 : 1.1)
                            .foregroundStyle(.white.opacity(0.62))
                        Text(themesSummary)
                            .font(.system(size: 26))
                            .foregroundStyle(.white.opacity(0.76))
                    }
                }
            } else {
                Text(L10n.t("No detailed Parents Guide advisory found for this title.", language: lang))
                    .font(.system(size: 28))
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
    @Environment(\.ozTheme) private var theme
    @State private var info: MediaInfoDetails?
    @State private var isLoading = true
    @FocusState private var focusedPlay: Bool

    let movie: StreamItem
    let historyEntry: WatchHistoryEntry?
    let isFavourite: Bool
    let downloadManager: DownloadManager
    let maxMovieRating: String
    let onToggleFavourite: () -> Void
    let onStartDownload: () -> Void
    let loadDetails: () async -> MediaInfoDetails
    let onBack: () -> Void
    var relatedItems: [StreamItem] = []
    var onSelectRelated: (StreamItem) -> Void = { _ in }
    var onSelectPerson: (InSightPerson) -> Void = { _ in }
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
                    contentMode: .fill,
                    maxPixelSize: 1280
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
                                .font(.system(size: 32, weight: .semibold))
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
                                .font(.system(size: 50, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .lineLimit(2)

                            HStack(spacing: 14) {
                                Button {
                                    onPlay(false, isRestricted)
                                } label: {
                                    Label(
                                        L10n.t(isRestricted ? "Restricted · Enter PIN to Play" : (canResume ? "Resume" : "Play"), language: lang),
                                        systemImage: isRestricted ? "lock.fill" : "play.fill"
                                    )
                                    .font(.system(size: 30, weight: .bold))
                                }
                                .buttonStyle(OzButtonStyle(variant: .primary, cornerRadius: 15, horizontalPadding: 24, verticalPadding: 14))
                                .focused($focusedPlay)

                                if canResume {
                                    Button {
                                        onPlay(true, isRestricted)
                                    } label: {
                                        Label(L10n.t("Start from Beginning", language: lang), systemImage: "gobackward")
                                            .font(.system(size: 26, weight: .semibold))
                                            .lineLimit(1)
                                    }
                                    .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 15, horizontalPadding: 18, verticalPadding: 14))
                                }
                            }

                            if let info {
                                MediaMetadataChipsBar(info: info)
                            }

                            if let genre = info?.genre {
                                Text(genre)
                                    .font(.system(size: 28, weight: .semibold))
                                    .foregroundStyle(theme.accent)
                                    .lineLimit(1)
                            }

                            if isLoading {
                                HStack(spacing: 14) {
                                    ProgressView().tint(theme.accent)
                                    Text(L10n.t("Loading IMDb details & Parents Guide…", language: lang))
                                        .font(.system(size: 29, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.75))
                                }
                            } else if let plot = info?.plot {
                                Text(plot)
                                    .font(.system(size: 30))
                                    .foregroundStyle(.white.opacity(0.88))
                                    .lineLimit(5)
                            }

                            let creditedPeople = InSightEngine.extractPeople(from: info)
                            if !creditedPeople.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 12) {
                                        ForEach(creditedPeople) { person in
                                            Button {
                                                onSelectPerson(person)
                                            } label: {
                                                HStack(spacing: 8) {
                                                    Image(systemName: person.role == .director ? "megaphone.fill" : "person.fill")
                                                        .font(.system(size: 18, weight: .bold))
                                                        .foregroundStyle(theme.accent)
                                                    VStack(alignment: .leading, spacing: 1) {
                                                        Text(person.name)
                                                            .font(.system(size: 23, weight: .bold, design: .rounded))
                                                            .foregroundStyle(.white)
                                                        Text(person.role.rawValue)
                                                            .font(.system(size: 17, weight: .semibold))
                                                            .foregroundStyle(.white.opacity(0.58))
                                                    }
                                                }
                                                .padding(.horizontal, 16)
                                                .padding(.vertical, 9)
                                                .background(Color.white.opacity(0.09), in: Capsule())
                                            }
                                            .buttonStyle(OzPillButtonStyle())
                                        }
                                    }
                                    .padding(.vertical, 4)
                                }
                                .scrollClipDisabled()
                            }

                            HStack(spacing: 14) {

                                Button {
                                    onToggleFavourite()
                                } label: {
                                    Image(systemName: isFavourite ? "bookmark.fill" : "bookmark")
                                        .font(.system(size: 30, weight: .semibold))
                                        .foregroundStyle(isFavourite ? theme.accent : .white)
                                }
                                .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 15, horizontalPadding: 18, verticalPadding: 14))
                                .accessibilityLabel(L10n.t(isFavourite ? "In My List" : "Add to My List", language: lang))

                                let downloadedMovie = downloadManager.downloadedItem(section: .movies, itemID: movie.id)
                                let movieDownloadJob = downloadManager.activeJob(section: .movies, itemID: movie.id)
                                if let downloadedMovie {
                                    Button {
                                        downloadManager.deleteDownload(id: downloadedMovie.id)
                                    } label: {
                                        Label(downloadedMovie.formattedSize, systemImage: "checkmark.circle.fill")
                                            .font(.system(size: 26, weight: .semibold))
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
                                        .font(.system(size: 26, weight: .semibold))
                                        .foregroundStyle(movieDownloadJob.state == .paused ? .orange : theme.accent)
                                        .lineLimit(1)
                                    }
                                    .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 15, horizontalPadding: 18, verticalPadding: 14))
                                } else {
                                    Button {
                                        onStartDownload()
                                    } label: {
                                        Label(L10n.t("Download", language: lang), systemImage: "arrow.down.circle")
                                            .font(.system(size: 26, weight: .semibold))
                                            .lineLimit(1)
                                    }
                                    .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 15, horizontalPadding: 18, verticalPadding: 14))
                                }
                            }
                            .padding(.top, 6)

                            if let notice = downloadManager.statusNotice {
                                Text(L10n.t(notice, language: lang))
                                    .font(.system(size: 24, weight: .semibold))
                                    .foregroundStyle(.orange)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .focusSection()

                    ParentsGuideCardView(info: info, isLoading: isLoading)
                        .focusable()

                    if !relatedItems.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("More Like This")
                                .font(.system(size: 34, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 22) {
                                    ForEach(relatedItems) { related in
                                        Button {
                                            onSelectRelated(related)
                                        } label: {
                                            StreamCard(item: related, section: .movies, posterHeight: 285)
                                                .frame(width: 220)
                                        }
                                        .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.05, fillOnFocus: true))
                                    }
                                }
                                .padding(.vertical, 18)
                                .padding(.horizontal, 10)
                            }
                            .scrollClipDisabled()
                        }
                        .focusSection()
                    }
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
    private let ciContext = CIContext()

    var qrImage: UIImage?
    var statusMessage: String?

    func start(onReceive: @escaping @MainActor @Sendable (ProviderCredentials) -> Void) {
        stop()
        guard let ip = Self.localWiFiIPv4Address() else {
            statusMessage = "Connect Apple TV to your local network or enter the details on the TV."
            return
        }
        guard let listener = try? NWListener(using: .tcp) else {
            statusMessage = "Phone setup is unavailable. Try again or enter the details on the TV."
            return
        }
        let token = UUID().uuidString
        let deliver: @MainActor @Sendable (ProviderCredentials) -> Bool = { [weak self, weak listener] received in
            guard let self, let listener, self.listener === listener else { return false }
            self.stop()
            onReceive(received)
            return true
        }
        listener.newConnectionHandler = { connection in
            connection.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(10)) { connection.cancel() }
            Self.handle(connection: connection, token: token, onReceive: deliver)
        }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            Task { @MainActor [weak self, weak listener] in
                guard let self, let listener, self.listener === listener else { return }
                switch state {
                case .ready:
                    if let port = listener.port?.rawValue, let image = self.makeQRImage(from: "http://\(ip):\(port)/?t=\(token)") {
                        self.qrImage = image
                    } else {
                        self.stop()
                        self.statusMessage = "Phone setup is unavailable. Try again or enter the details on the TV."
                    }
                case .failed:
                    self.stop()
                    self.statusMessage = "Phone setup is unavailable. Try again or enter the details on the TV."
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
        qrImage = nil
        statusMessage = nil
    }

    nonisolated private static func handle(
        connection: NWConnection,
        token: String,
        buffered: Data = Data(),
        onReceive: @escaping @MainActor @Sendable (ProviderCredentials) -> Bool
    ) {
        connection.receive(
            minimumIncompleteLength: 1, maximumLength: PhoneSetupHTTP.maxRequestBytes - buffered.count
        ) { data, _, complete, error in
            guard let data, !data.isEmpty, error == nil else {
                connection.cancel()
                return
            }
            var bytes = buffered
            bytes.append(data)
            switch PhoneSetupHTTP.decodeRequest(bytes) {
            case .waiting where !complete:
                Self.handle(connection: connection, token: token, buffered: bytes, onReceive: onReceive)
                return
            case .waiting, .invalid:
                Self.sendHTTP(connection: connection, status: "400 Bad Request", body: "<h3>Incomplete request. Scan the code again.</h3>")
            case .complete(let method, let target, let body):
                guard PhoneSetupHTTP.extractQueryToken(fromRequestTarget: target) == token else {
                    Self.sendHTTP(connection: connection, status: "403 Forbidden", body: "<h3>Scan the QR code on your Apple TV.</h3>")
                    return
                }
                if method == "POST" {
                    if let creds = PhoneSetupHTTP.parseCredentials(fromFormBody: body) {
                        Task { @MainActor in
                            if onReceive(creds) {
                                let html = PhoneSetupHTTP.renderHTMLPage(current: .empty, saved: true, token: token)
                                Self.sendHTTP(connection: connection, status: "200 OK", body: html)
                            } else {
                                Self.sendHTTP(connection: connection, status: "410 Gone", body: "<h3>Phone setup ended. Open Add Provider on your Apple TV to get a new code.</h3>")
                            }
                        }
                    } else {
                        let html = PhoneSetupHTTP.renderHTMLPage(current: .empty, saved: false, token: token, invalid: true)
                        Self.sendHTTP(connection: connection, status: "400 Bad Request", body: html)
                    }
                } else {
                    let html = PhoneSetupHTTP.renderHTMLPage(current: .empty, saved: false, token: token)
                    Self.sendHTTP(connection: connection, status: "200 OK", body: html)
                }
            }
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
    @Environment(\.ozTheme) private var theme
    @Binding var receivedSetup: OzDeviceSetupPayload?
    @State private var profiles: [SavedProviderProfile] = []
    @State private var expandedID: String?
    @State private var draft: SavedProviderDraft?
    @State private var initialDraft: SavedProviderDraft?
    @State private var showingEditor = false
    @State private var focusAfterEditor: Focus = .add
    @State private var importedSetup: OzDeviceSetupPayload?
    @State private var entry: Entry = .phone
    @State private var advanced = false
    @State private var syncOnConnect: Bool?
    @State private var issue: SavedProviderIssue?
    @State private var failedSwitchID: String?
    @State private var confirmation: Confirmation?
    @State private var switchPrompt: SwitchPrompt?
    @State private var saving = false
    @State private var nearbyImportID: UUID?
    @State private var nearbySync = NearbyProviderSync()
    @State private var phoneServer = PhoneSetupServer()
    @State private var setupPairingCode: String?
    @FocusState private var focus: Focus?
    @FocusState private var keepProviderFocused: Bool

    struct ActiveStats {
        let liveCount: Int
        let moviesCount: Int
        let seriesCount: Int
        let maxConnections: Int?
        let lastSyncedAt: Date?
    }

    let initialCredentials: ProviderCredentials
    let initialSyncWithICloud: Bool
    var allowsCancel = true
    var isDemoMode = false
    let currentProviderName: String
    let switchResult: ProviderSwitchSummary?
    let pendingDownloads: Int
    let pendingReminders: Int
    let hostSync: NearbyProviderSync?
    var activeStats: ActiveStats? = nil
    let onTryDemo: (() -> Void)?
    let onRemoveProvider: (SavedProviderProfile, Bool) -> Void
    let onSave: (SavedProviderRequest, Bool, OzSyncBundle?) async -> SavedProviderIssue?

    private enum Entry { case phone, manual, copy }
    private enum Focus: Hashable { case add, row(String), use(String), edit(String), manual, server, save, copy }
    private enum Confirmation {
        case save(SavedProviderRequest, OzSyncBundle?)
        case remove(SavedProviderProfile)
        case discard
    }

    private struct SwitchPrompt: Identifiable {
        enum Target {
            case saved(SavedProviderRequest, OzSyncBundle?)
            case demo
        }

        let id = UUID()
        let target: Target
        let previousScope: String
    }

    private var currentScope: String {
        ProviderScopeKey.make(from: initialCredentials, isDemoMode: isDemoMode)
    }

    private var selectedID: String? {
        initialCredentials.isComplete ? SavedProviderProfile.profileID(for: initialCredentials) : nil
    }

    private var orderedProfiles: [SavedProviderProfile] {
        guard !isDemoMode, let selectedID, let selected = profiles.first(where: { $0.id == selectedID }) else { return profiles }
        return [selected] + profiles.filter { $0.id != selectedID }
    }

    private func t(_ key: String) -> String { L10n.t(key, language: lang) }

    var body: some View {
        withConfirmation(hub.disabled(saving), inEditor: false)
            .fullScreenCover(isPresented: $showingEditor, onDismiss: clearEditor) {
                if let editor = Binding($draft) { editorSheet(editor) }
            }
            .interactiveDismissDisabled(saving)
            .onAppear {
                reload()
                returnFocus(to: orderedProfiles.first.map { .row($0.id) } ?? .add)
            }
            .onChange(of: initialCredentials) { _, _ in
                nearbySync.stopSharing()
                reload()
            }
            .onChange(of: initialSyncWithICloud) { _, _ in
                nearbySync.stopSharing()
                reload()
            }
            .onChange(of: draft) { _, _ in issue = nil }
            .onChange(of: receivedSetup) { _, setup in
                if let setup { reviewSetup(setup) }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSUbiquitousKeyValueStore.didChangeExternallyNotification)) { _ in
                if initialSyncWithICloud { reload() }
            }
            .onDisappear {
                phoneServer.stop()
                stopCopy()
                nearbySync.stopSharing()
            }
    }

    private func withConfirmation(_ content: some View, inEditor: Bool) -> some View {
        content.alert(
            t("Confirm provider change"),
            isPresented: Binding(
                get: { confirmation != nil && showingEditor == inEditor },
                set: { if !$0 && showingEditor == inEditor { confirmation = nil } }
            ),
            presenting: confirmation
        ) { pending in
            confirmationButtons(pending)
        } message: { pending in
            Text(message(for: pending))
        }
        .fullScreenCover(item: Binding(
            get: { showingEditor == inEditor ? switchPrompt : nil },
            set: { if showingEditor == inEditor { switchPrompt = $0 } }
        )) { prompt in
            switchConfirmation(prompt)
        }
    }

    private var inspectedProfile: SavedProviderProfile? {
        if let expandedID, let match = orderedProfiles.first(where: { $0.id == expandedID }) {
            return match
        }
        return orderedProfiles.first
    }

    private var hub: some View {
        let close: (() -> Void)? = allowsCancel ? { closeHub() } : nil
        return OzTVModalShell(
            style: .fullScreen,
            title: t("Providers"),
            subtitle: t("Connect your TV service via Xtream Codes or M3U. Favourites and watch history stay with each provider."),
            onClose: close,
            trailingHeader: {
                if !orderedProfiles.isEmpty {
                    HStack(spacing: 14) {
                        if let onTryDemo {
                            action(isDemoMode ? "Exit Demo" : "Try Demo Streams", "play.rectangle.on.rectangle") {
                                tryDemo(onTryDemo)
                            }
                        }
                        action("Add Provider", "plus", primary: true) { openEditor() }
                            .focused($focus, equals: .add)
                    }
                }
            }
        ) {
            hubContent
        }
    }

    private var hubContent: some View {
        HStack(alignment: .top, spacing: 36) {
            // Left Column: Saved Providers list (or rich empty-state onboarding)
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 12) {
                    Text(t("Saved Providers"))
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text("\(orderedProfiles.count)")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(theme.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(theme.accent.opacity(0.16), in: Capsule())
                    Spacer()
                }

                if orderedProfiles.isEmpty {
                    VStack(alignment: .leading, spacing: 18) {
                        Image(systemName: "server.rack")
                            .font(.system(size: 46, weight: .semibold))
                            .foregroundStyle(theme.accent)
                        Text(t("No providers saved yet"))
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                        Text(t("Add the login or playlist link from your TV service, or scan a QR code from your phone to get started in seconds."))
                            .font(.system(size: 23, weight: .medium))
                            .foregroundStyle(.white.opacity(0.72))
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 16) {
                            action("Add Provider", "plus", primary: true) { openEditor() }
                                .focused($focus, equals: .add)
                            if let onTryDemo {
                                action(isDemoMode ? "Exit Demo" : "Try Demo Streams", "play.rectangle.on.rectangle") {
                                    tryDemo(onTryDemo)
                                }
                            }
                        }
                        .padding(.top, 4)
                    }
                    .padding(32)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
                } else {
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(orderedProfiles) { profile in
                                providerRow(profile)
                            }
                        }
                        .padding(10)
                    }
                }

                if draft == nil, let issue,
                   !profiles.contains(where: { $0.id == failedSwitchID }) {
                    help(t(issue.rawValue), isError: true)
                }
                if saving && draft == nil {
                    HStack(spacing: 12) {
                        ProgressView().tint(theme.accent)
                        Text(t("Connecting…"))
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.82))
                    }
                    .padding(.top, 6)
                }
                Spacer(minLength: 0)
            }
            .frame(width: 720)
            .focusSection()

            // Right Column: Selected Provider Inspector + Always-Visible Sync & Devices
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 24) {
                    if let inspected = inspectedProfile {
                        providerInspectorCard(inspected)
                    } else if isDemoMode {
                        demoInspectorCard
                    }
                    syncDevicesCard
                }
                .padding(6)
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .focusSection()
        }
        .padding(.horizontal, 54)
        .padding(.top, 10)
        .padding(.bottom, 34)
        .onChange(of: focus) { _, newFocus in
            if case .row(let id) = newFocus {
                expandedID = id
            }
        }
    }

    private var demoInspectorCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "play.rectangle.on.rectangle.fill")
                    .font(.system(size: 32, weight: .bold))
                    .foregroundStyle(theme.accent)
                Text(t("Demo Streams Active"))
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                Spacer()
                Text(t("ACTIVE"))
                    .font(.system(size: 18, weight: .heavy, design: .rounded))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(theme.accent, in: Capsule())
            }
            Text(t("You are browsing OzOTV’s built-in demo streams. Add your own provider anytime to load your full live channels, movies, and series."))
                .font(.system(size: 23, weight: .medium))
                .foregroundStyle(.white.opacity(0.74))
                .fixedSize(horizontal: false, vertical: true)
            if let switchResult {
                ProviderSwitchResultCard(summary: switchResult).id(switchResult.id)
            }
        }
        .padding(30)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
    }

    private func providerInspectorCard(_ profile: SavedProviderProfile) -> some View {
        let active = profile.id == selectedID && !isDemoMode
        let result = active ? switchResult : nil
        let failure = failedSwitchID == profile.id && !active ? issue : nil
        let connection = connectionLabel(profile)
        let isM3U = profile.credentials.sourceType == .m3u

        return VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .top, spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(active ? theme.accent.opacity(0.18) : Color.white.opacity(0.08))
                    Image(systemName: active ? "checkmark.seal.fill" : "server.rack")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(active ? theme.accent : .white.opacity(0.8))
                }
                .frame(width: 68, height: 68)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 12) {
                        Text(profile.name)
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(active ? t("IN USE") : t("SAVED"))
                            .font(.system(size: 17, weight: .heavy, design: .rounded))
                            .foregroundStyle(active ? .black : .white.opacity(0.85))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(active ? theme.accent : Color.white.opacity(0.14), in: Capsule())
                        Text(isM3U ? "M3U" : "Xtream")
                            .font(.system(size: 17, weight: .bold, design: .rounded))
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 5)
                            .background(Color.white.opacity(0.10), in: Capsule())
                    }
                    Text(connection)
                        .font(.system(size: 22, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
            }

            if active, let stats = activeStats {
                let fourthValue: String = {
                    if let maxConn = stats.maxConnections {
                        return "\(maxConn) \(maxConn == 1 ? t("stream") : t("streams"))"
                    }
                    if let synced = stats.lastSyncedAt {
                        return synced.formatted(date: .omitted, time: .shortened)
                    }
                    return t("Connected")
                }()
                let fourthLabel = stats.maxConnections != nil ? t("Stream Limit") : t("Last Synced")

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 4), spacing: 14) {
                    providerStatTile(label: t("Live TV"), value: stats.liveCount.formatted(), icon: "dot.radiowaves.left.and.right")
                    providerStatTile(label: t("Movies"), value: stats.moviesCount.formatted(), icon: "film")
                    providerStatTile(label: t("Series"), value: stats.seriesCount.formatted(), icon: "tv")
                    providerStatTile(label: fourthLabel, value: fourthValue, icon: stats.maxConnections != nil ? "rectangle.split.2x2" : "clock")
                }
            }

            if let failure {
                VStack(alignment: .leading, spacing: 6) {
                    help(t(failure.rawValue), isError: true)
                    help(L10n.format("{1} is still active.", currentProviderName, language: lang))
                }
            }

            if let result {
                ProviderSwitchResultCard(summary: result).id(result.id)
            }

            Divider().overlay(Color.white.opacity(0.10))

            HStack(spacing: 16) {
                if !active {
                    action(failure == nil ? "Use Provider" : "Retry", failure == nil ? "play.fill" : "arrow.clockwise", primary: true) {
                        if failure == .connection, pendingDownloads == 0, pendingReminders == 0 { save(.use(profile), bundle: nil) }
                        else { submit(.use(profile)) }
                    }
                    .focused($focus, equals: .use(profile.id))
                    .accessibilityLabel(L10n.format(failure == nil ? "Use {1}" : "Retry {1}", profile.name, language: lang) + ", " + connection)
                }
                action(failure == nil ? "Edit Connection" : "Edit connection", "pencil", primary: active) {
                    openEditor(editing: profile)
                }
                .focused($focus, equals: .edit(profile.id))
                .accessibilityLabel(L10n.format("Edit {1}", profile.name, language: lang) + ", " + connection)

                action("Remove", "trash") { confirmation = .remove(profile) }
                    .accessibilityLabel(L10n.format("Remove {1}", profile.name, language: lang) + ", " + connection)
                Spacer(minLength: 0)
            }
            .focusSection()
        }
        .padding(30)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(active ? theme.accent.opacity(0.35) : Color.white.opacity(0.10), lineWidth: 1.5)
        )
    }

    private func providerStatTile(label: String, value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(theme.accent)
                Text(label)
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }
            Text(value)
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var syncDevicesCard: some View {
        let enabled = syncOnConnect ?? initialSyncWithICloud
        let isSharingNow = hostSync?.isSharing == true || nearbySync.isSharing
        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "icloud.and.arrow.up")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(theme.accent)
                Text(t("Sync & Devices"))
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                Spacer()
                if isSharingNow {
                    Label(t("Sharing on Wi-Fi"), systemImage: "wifi")
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(theme.accent, in: Capsule())
                }
            }

            Text(t("Keep saved providers synced across your Apple devices via iCloud, or share login details with another TV or iPhone on the same Wi-Fi."))
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(.white.opacity(0.68))
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 16) {
                Button {
                    syncOnConnect = !enabled
                } label: {
                    Label(t("Sync with iCloud") + " · " + t(enabled ? "On" : "Off"), systemImage: enabled ? "icloud.fill" : "icloud.slash")
                        .font(.system(size: 23, weight: .semibold, design: .rounded))
                }
                .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 12))

                if initialCredentials.isComplete && hostSync?.isSharing != true {
                    action(nearbySync.isSharing ? "Stop Sharing" : "Share on Wi-Fi", "wifi") {
                        if nearbySync.isSharing { nearbySync.stopSharing() }
                        else { nearbySync.startSharing(credentials: initialCredentials) }
                    }
                }
                Spacer(minLength: 0)
            }
            .focusSection()

            if syncOnConnect != nil && syncOnConnect != initialSyncWithICloud {
                help(t("Sync changes take effect the next time you connect to a provider."))
            } else if isSharingNow {
                help(t("Provider sharing is on."))
            } else if let status = nearbySync.statusMessage {
                help(t(status))
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.09), lineWidth: 1))
    }

    private func editorSheet(_ editor: Binding<SavedProviderDraft>) -> some View {
        let content = OzTVModalShell(
            style: .inspector(width: 825),
            title: t(editor.wrappedValue.original == nil ? "Add Provider" : "Edit Provider"),
            onClose: closeEditor
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    switch entry {
                    case .phone: phoneEntry
                    case .manual: manualEntry(editor)
                    case .copy: copyEntry
                    }
                    if let issue { help(t(issue.rawValue), isError: true) }
                    if saving { ProgressView(t("Connecting…")) }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 8)
            }
        }
        .disabled(saving)
        .interactiveDismissDisabled(saving || draft != initialDraft)
        .onAppear { returnFocus(to: entry == .phone ? .manual : .server) }
        return withConfirmation(content, inEditor: true)
    }

    private func reviewSetup(_ setup: OzDeviceSetupPayload) {
        receivedSetup = nil
        guard showingEditor, draft != nil, entry == .copy, !saving else { return }
        let id = SavedProviderProfile.profileID(for: setup.credentials)
        let original = draft?.original ?? profiles.first { $0.id == id }
        let value = SavedProviderDraft(editing: original)
            .withConnection(setup.credentials, includeGuideSettings: true)
        importedSetup = setup
        draft = value
        entry = .manual
        returnFocus(to: value.issue(in: profiles) == nil ? .save : .server)
    }

    @ViewBuilder
    private func confirmationButtons(_ pending: Confirmation) -> some View {
        switch pending {
        case .remove(let profile):
            Button(t("Keep Provider"), role: .cancel) {}
            Button(t("Remove"), role: .destructive) { remove(profile) }
        case .save(let request, let bundle):
            Button(t("Cancel"), role: .cancel) {}
            Button(t(requestTitleKey(request, importingBundle: bundle != nil))) { save(request, bundle: bundle) }
        case .discard:
            Button(t("Cancel"), role: .cancel) {}
            Button(t("Discard"), role: .destructive) { resetEditor() }
        }
    }

    private func switchConfirmation(_ prompt: SwitchPrompt) -> some View {
        let name: String
        let detail: String?
        let title: String
        let actionTitle: String
        switch prompt.target {
        case .saved(let request, _):
            name = request.name
            detail = switchDestinationLabel(request)
            title = "Switch provider?"
            actionTitle = "Switch Provider"
        case .demo:
            let selected = profiles.first { $0.id == selectedID }
            if isDemoMode {
                name = selected?.name ?? (initialCredentials.isComplete ? SavedProviderProfile.defaultName(for: initialCredentials) : t("No provider configured"))
                detail = selected.map(connectionLabel)
            } else {
                name = t("Demo Streams")
                detail = nil
            }
            title = isDemoMode ? "Exit Demo" : "Switch provider?"
            actionTitle = isDemoMode ? "Exit Demo" : "Try Demo Streams"
        }
        return OzTVModalShell(
            style: .dialog(width: 940),
            title: t(title),
            onClose: { switchPrompt = nil }
        ) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 24) {
                    switchEndpoint("Current provider", name: currentProviderName,
                                   detail: isDemoMode ? nil : profiles.first(where: { $0.id == selectedID }).map(connectionLabel))
                    Image(systemName: "arrow.forward").font(.title2).accessibilityHidden(true)
                    switchEndpoint("New provider", name: name, detail: detail)
                }

                help(t("Favourites and watch history stay with each provider."))

                if pendingDownloads > 0 || pendingReminders > 0 {
                    ProviderSwitchCounts(
                        title: "Will be cancelled",
                        counts: [("Download jobs", pendingDownloads), ("Programme reminders", pendingReminders)],
                        warning: true
                    )
                }

                if case .saved(let request, let bundle) = prompt.target {
                    if case .save(let value) = request, let original = value.original {
                        help(L10n.format("Replace the saved details for {1}?", original.name, language: lang))
                    }
                    if let bundle {
                        help(L10n.format("Also imports profiles, saved data, and settings from {1}.", bundle.deviceName, language: lang))
                    }
                    if let syncOnConnect, syncOnConnect != initialSyncWithICloud {
                        help(t(syncOnConnect ? "Provider sync with iCloud will turn on." : "Provider sync with iCloud will turn off on this device."))
                    }
                }

                HStack(spacing: 16) {
                    action("Stay on this provider", "arrow.uturn.backward") { switchPrompt = nil }
                        .focused($keepProviderFocused)
                    action(actionTitle, "arrow.forward", primary: true) {
                        switchPrompt = nil
                        guard currentScope == prompt.previousScope else {
                            issue = .stale
                            reload()
                            return
                        }
                        switch prompt.target {
                        case .saved(let request, let bundle):
                            save(request, bundle: bundle)
                        case .demo:
                            if let onTryDemo { runDemo(onTryDemo) }
                        }
                    }
                }
                .focusSection()
            }
        }
        .onAppear { DispatchQueue.main.async { keepProviderFocused = true } }
    }

    private func switchDestinationLabel(_ request: SavedProviderRequest) -> String {
        switch request {
        case .use(let profile): connectionLabel(profile)
        case .save(let draft): SavedProviderProfile.connectionLabel(for: draft.connection)
        }
    }

    private func switchEndpoint(_ label: String, name: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            help(t(label))
            Text(name).font(.system(size: 30, weight: .bold)).lineLimit(2)
            if let detail { help(detail).lineLimit(2) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func providerRow(_ profile: SavedProviderProfile) -> some View {
        let active = profile.id == selectedID && !isDemoMode
        let selected = inspectedProfile?.id == profile.id
        let connection = connectionLabel(profile)
        let card = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return Button {
            issue = nil
            failedSwitchID = nil
            expandedID = profile.id
            returnFocus(to: active ? .edit(profile.id) : .use(profile.id))
        } label: {
            HStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(active ? theme.accent.opacity(0.18) : Color.white.opacity(0.08))
                    Image(systemName: active ? "checkmark.circle.fill" : "server.rack")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(active ? theme.accent : .white.opacity(0.75))
                }
                .frame(width: 54, height: 54)

                VStack(alignment: .leading, spacing: 4) {
                    Text(profile.name)
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(connection)
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)
                }
                Spacer(minLength: 10)
                if active {
                    Text(t("In use"))
                        .font(.system(size: 18, weight: .bold, design: .rounded))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(theme.accent, in: Capsule())
                }
                Image(systemName: "chevron.forward")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(.white.opacity(selected ? 0.85 : 0.35))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .background(selected ? theme.accent.opacity(0.12) : Color.white.opacity(0.06), in: card)
            .overlay(
                card.strokeBorder(selected ? theme.accent.opacity(0.65) : Color.white.opacity(0.08), lineWidth: 1.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(OzCardButtonStyle(cornerRadius: 18, focusScale: 1.02, fillOnFocus: false, focusBorderColor: theme.accent))
        .focused($focus, equals: .row(profile.id))
    }

    private var phoneEntry: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(t("Type on your phone")).font(.system(size: 30, weight: .bold))
            HStack(alignment: .center, spacing: 24) {
                VStack(alignment: .leading, spacing: 10) {
                    help(t("Scan with your phone camera on the same network. Then review and save on this TV."))
                    if let status = phoneServer.statusMessage {
                        help(t(status), isError: true)
                        action("Retry", "arrow.clockwise") { startPhoneEntry() }
                    } else if phoneServer.qrImage == nil {
                        ProgressView(t("Starting phone setup…"))
                    }
                }
                Spacer(minLength: 0)
                if let qrImage = phoneServer.qrImage {
                    Image(uiImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 232, height: 232)
                        .padding(16)
                        .background(.white, in: RoundedRectangle(cornerRadius: 14))
                        .accessibilityLabel(t("Phone setup QR code"))
                }
            }
            HStack(spacing: 14) {
                action("Enter on Apple TV", "keyboard", primary: true) { changeEntry(to: .manual, focus: .server) }
                    .focused($focus, equals: .manual)
                action("Copy from OzOTV", "rectangle.on.rectangle") { changeEntry(to: .copy, focus: .copy) }
            }
            .focusSection()
        }
        .onAppear(perform: startPhoneEntry)
        .onDisappear { phoneServer.stop() }
    }

    private func manualEntry(_ editor: Binding<SavedProviderDraft>) -> some View {
        let value = editor.wrappedValue
        let isM3U = value.credentials.sourceType == .m3u
        let request = SavedProviderRequest.save(value)
        let bundle = setupBundle(for: value)
        let validation = value.issue(in: profiles)
        return VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 14) {
                action("Xtream Codes", "person.badge.key.fill", primary: !isM3U) { editor.credentials.sourceType.wrappedValue = .xtream }
                    .accessibilityAddTraits(!isM3U ? .isSelected : [])
                action("M3U / M3U8 Playlist", "link", primary: isM3U) { editor.credentials.sourceType.wrappedValue = .m3u }
                    .accessibilityAddTraits(isM3U ? .isSelected : [])
            }
            .focusSection()

            field(
                isM3U ? "M3U Playlist URL (https://example.com/playlist.m3u)" : "Server URL (https://example.com:8080)",
                text: editor.credentials.server, url: true
            )
            .focused($focus, equals: .server)
            if !isM3U {
                field("Username", text: editor.credentials.username)
                SecureField(t("Password"), text: editor.credentials.password)
                    .font(.system(size: 25))
            }
            if let validation { validationMessage(validation) }

            if let bundle {
                help(L10n.format("Also imports profiles, saved data, and settings from {1}.", bundle.deviceName, language: lang))
            }
            if value.original != nil && bundle == nil && !request.appliesToSelection(initialCredentials) {
                help(t("The active provider will not change."))
            } else if let selectedID, let active = profiles.first(where: { $0.id == selectedID }),
                      value.original?.id != selectedID, !isDemoMode {
                help(L10n.format("{1} will become active. {2} will stay saved.", value.resolvedName, active.name, language: lang))
            }
            if bundle != nil || request.appliesToSelection(initialCredentials) {
                help(t((syncOnConnect ?? initialSyncWithICloud) ? "Sync with iCloud" : "Local Device Only"))
            }

            HStack(spacing: 14) {
                action(requestTitleKey(request, importingBundle: bundle != nil), "checkmark", primary: true) { submit(request, bundle: bundle) }
                    .focused($focus, equals: .save)
                    .disabled(validation != nil)
                action("Cancel", "xmark", perform: closeEditor)
            }
            .focusSection()

            action("Name & TV guide", advanced ? "chevron.up" : "chevron.down") { advanced.toggle() }
            if advanced {
                field("Display name (optional)", text: editor.name)
                field("Optional XMLTV EPG URL (.xml / .xml.gz)", text: editor.credentials.xmltvURL, url: true)
                Button {
                    let options = EPGOffsetFormatter.standardMinuteOptions
                    let next = options.firstIndex(of: value.credentials.epgOffsetMinutes).map { ($0 + 1) % options.count } ?? 0
                    editor.credentials.epgOffsetMinutes.wrappedValue = options[next]
                } label: {
                    Text(t("EPG Time Shift") + " · " + EPGOffsetFormatter.label(forMinutes: value.credentials.epgOffsetMinutes))
                        .font(.system(size: 23, weight: .semibold))
                }
                .buttonStyle(OzButtonStyle(variant: .secondary))
            }
            if importedSetup == nil {
                HStack(spacing: 14) {
                    action("Type on your phone", "qrcode") { changeEntry(to: .phone, focus: .manual) }
                    action("Copy from OzOTV", "rectangle.on.rectangle") { changeEntry(to: .copy, focus: .copy) }
                }
                .focusSection()
            }
        }
    }

    private var copyEntry: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(t("Copy from OzOTV")).font(.system(size: 30, weight: .bold))
            if let setupPairingCode {
                help(t("Open OzOTV on iPhone → Settings → Sync & Devices to transfer provider, profiles & tastes"))
                Text(setupPairingCode)
                    .font(.system(size: 48, weight: .bold, design: .monospaced))
                    .foregroundStyle(theme.accent)
            }
            if nearbySync.discoveredPeers.isEmpty {
                help(t("Looking for nearby Apple TVs on Wi-Fi…"))
            }
            ForEach(nearbySync.discoveredPeers) { peer in
                Button {
                    let requestID = UUID()
                    nearbyImportID = requestID
                    nearbySync.importCredentials(from: peer) { result in
                        guard showingEditor, entry == .copy, nearbyImportID == requestID else { return }
                        nearbyImportID = nil
                        guard let result else {
                            issue = .connection
                            return
                        }
                        acceptCredentials(result, includeGuideSettings: draft?.original == nil)
                    }
                } label: {
                    Label(L10n.format("Import from {1}", peer.name, language: lang), systemImage: "appletv.fill")
                        .font(.system(size: 24, weight: .semibold))
                }
                .buttonStyle(OzButtonStyle(variant: .primary))
                .disabled(nearbyImportID != nil)
            }
            if nearbyImportID != nil { ProgressView(t("Connecting…")) }
            HStack(spacing: 14) {
                action("Enter on Apple TV", "keyboard") { changeEntry(to: .manual, focus: .server) }
                    .focused($focus, equals: .copy)
                action("Type on your phone", "qrcode") { changeEntry(to: .phone, focus: .manual) }
            }
            .focusSection()
        }
        .onAppear {
            if let hostSync {
                let code = String(format: "%04d", Int.random(in: 1000...9999))
                setupPairingCode = code
                hostSync.activeSetupPairingCode = code
                hostSync.startCompanionHost()
            }
            nearbySync.startBrowsing()
        }
        .onDisappear(perform: stopCopy)
    }

    private func stopCopy() {
        if hostSync?.activeSetupPairingCode == setupPairingCode {
            hostSync?.activeSetupPairingCode = nil
        }
        setupPairingCode = nil
        nearbyImportID = nil
        nearbySync.stopBrowsing()
        if !nearbySync.isSharing { nearbySync.statusMessage = nil }
    }

    private func startPhoneEntry() {
        phoneServer.start { received in
            guard showingEditor, entry == .phone, draft != nil, !saving else { return }
            acceptCredentials(received, includeGuideSettings: false)
        }
    }

    private func acceptCredentials(_ credentials: ProviderCredentials, includeGuideSettings: Bool) {
        guard let draft else { return }
        let value = draft.withConnection(credentials, includeGuideSettings: includeGuideSettings)
        self.draft = value
        entry = .manual
        returnFocus(to: value.issue(in: profiles) == nil ? .save : .server)
    }

    private func changeEntry(to next: Entry, focus target: Focus) {
        if entry == .copy { stopCopy() }
        if entry == .phone { phoneServer.stop() }
        issue = nil
        entry = next
        returnFocus(to: target)
    }

    private func openEditor(editing original: SavedProviderProfile? = nil) {
        let value = SavedProviderDraft(editing: original)
        initialDraft = value
        advanced = false
        issue = nil
        failedSwitchID = nil
        entry = original == nil ? .phone : .manual
        draft = value
        focusAfterEditor = original.map { .edit($0.id) } ?? .add
        showingEditor = true
    }

    private func closeEditor() {
        guard !saving else { return }
        if draft != initialDraft {
            confirmation = .discard
        } else {
            resetEditor()
        }
    }

    private func resetEditor() {
        showingEditor = false
    }

    private func clearEditor() {
        draft = nil
        initialDraft = nil
        importedSetup = nil
        issue = nil
        returnFocus(to: focusAfterEditor)
    }

    private func closeHub() {
        guard !saving else { return }
        if draft != nil { closeEditor() }
        else { dismiss() }
    }

    private func returnFocus(to target: Focus) {
        DispatchQueue.main.async { focus = target }
    }

    private func reload() {
        profiles = SavedProvidersStore.load(includeICloud: initialSyncWithICloud)
        if let expandedID, !profiles.contains(where: { $0.id == expandedID }) { self.expandedID = nil }
    }

    private func connectionLabel(_ profile: SavedProviderProfile) -> String {
        let matches = profiles.filter { $0.name == profile.name && $0.connectionLabel == profile.connectionLabel }
        guard matches.count > 1, let index = matches.firstIndex(where: { $0.id == profile.id }) else { return profile.connectionLabel }
        return "\(profile.connectionLabel) · \(index + 1)"
    }

    private func setupBundle(for value: SavedProviderDraft) -> OzSyncBundle? {
        guard let importedSetup,
              SavedProviderProfile.profileID(for: importedSetup.credentials) == SavedProviderProfile.profileID(for: value.connection) else { return nil }
        return importedSetup.bundle
    }

    private func submit(_ request: SavedProviderRequest, bundle: OzSyncBundle? = nil) {
        issue = nil
        failedSwitchID = nil
        if case .save(let value) = request, let validation = value.issue(in: profiles) {
            issue = validation
            return
        }
        let previousScope = currentScope
        if !previousScope.isEmpty, bundle != nil || request.appliesToSelection(initialCredentials),
           ProviderScopeKey.make(from: request.credentials) != previousScope {
            switchPrompt = SwitchPrompt(target: .saved(request, bundle), previousScope: previousScope)
        } else if selectedID != nil || isDemoMode || bundle != nil || (syncOnConnect ?? initialSyncWithICloud) != initialSyncWithICloud {
            confirmation = .save(request, bundle)
        } else if case .save(let value) = request, value.original != nil {
            confirmation = .save(request, bundle)
        } else {
            save(request, bundle: bundle)
        }
    }

    private func save(_ request: SavedProviderRequest, bundle: OzSyncBundle?) {
        guard !saving else { return }
        let shouldSync = syncOnConnect ?? initialSyncWithICloud
        saving = true
        issue = nil
        failedSwitchID = nil
        Task {
            let failure = await onSave(request, shouldSync, bundle)
            reload()
            saving = false
            if let failure {
                issue = failure
                if case .use(let profile) = request { failedSwitchID = profile.id }
                returnFocus(to: failedSwitchID.map { .use($0) } ?? .save)
            } else {
                if bundle != nil || request.appliesToSelection(initialCredentials) { syncOnConnect = nil }
                let id = SavedProviderProfile.profileID(for: request.credentials)
                expandedID = id
                if showingEditor {
                    focusAfterEditor = .row(id)
                    resetEditor()
                } else {
                    returnFocus(to: .row(id))
                }
            }
        }
    }

    private func requestTitleKey(_ request: SavedProviderRequest, importingBundle: Bool) -> String {
        switch request {
        case .use: "Use Provider"
        case .save(let value):
            if importingBundle || value.original == nil { "Save & Connect" }
            else if request.appliesToSelection(initialCredentials) { "Save & Reconnect" }
            else { "Save Changes" }
        }
    }

    private func clearsCache(for profile: SavedProviderProfile, in remaining: [SavedProviderProfile]) -> Bool {
        let connection = profile.id == selectedID ? initialCredentials : profile.credentials
        let key = ProviderScopeKey.cacheAccountKey(from: connection)
        return !remaining.contains { $0.id != profile.id && ProviderScopeKey.cacheAccountKey(from: $0.credentials) == key }
    }

    private func remove(_ profile: SavedProviderProfile) {
        do {
            profiles = try SavedProvidersStore.remove(profile, syncToICloud: initialSyncWithICloud)
            nearbySync.stopSharing()
            onRemoveProvider(profile, clearsCache(for: profile, in: profiles))
            expandedID = nil
            returnFocus(to: profiles.first.map { .row($0.id) } ?? .add)
        } catch {
            failedSwitchID = nil
            issue = error
            reload()
        }
    }

    private func tryDemo(_ run: () -> Void) {
        if selectedID == nil && !isDemoMode && pendingDownloads == 0 && pendingReminders == 0 { runDemo(run) }
        else { switchPrompt = SwitchPrompt(target: .demo, previousScope: currentScope) }
    }

    private func runDemo(_ run: () -> Void) {
        run()
        if allowsCancel { dismiss() }
    }

    private func message(for pending: Confirmation) -> String {
        switch pending {
        case .save(let request, let bundle):
            var lines: [String]
            if bundle == nil, case .save(let value) = request, let original = value.original {
                lines = [L10n.format("Replace the saved details for {1}?", original.name, language: lang), connectionLabel(original),
                         t(request.appliesToSelection(initialCredentials) ? "OzOTV will connect with the new details." : "The active provider will not change.")]
            } else {
                lines = [L10n.format("Make {1} the active provider?", request.name, language: lang)]
                if case .use(let profile) = request { lines.append(connectionLabel(profile)) }
                if let bundle { lines.append(L10n.format("Also imports profiles, saved data, and settings from {1}.", bundle.deviceName, language: lang)) }
            }
            if (bundle != nil || request.appliesToSelection(initialCredentials)), let syncOnConnect, syncOnConnect != initialSyncWithICloud {
                lines.append(t(syncOnConnect ? "Provider sync with iCloud will turn on." : "Provider sync with iCloud will turn off on this device."))
            }
            return lines.joined(separator: "\n")
        case .remove(let profile):
            var lines = [
                L10n.format("Remove {1}? This deletes its saved connection, favourites, and watch history for all profiles.", profile.name, language: lang),
                connectionLabel(profile),
                t(clearsCache(for: profile, in: profiles)
                    ? "Its cached library will be deleted." : "The cached library is shared with another saved provider and will be kept.")
            ]
            if initialSyncWithICloud {
                lines.append(t("It also removes this provider’s synced lists, category settings, recent channels, and episode alerts from iCloud."))
            }
            if profile.id == selectedID {
                lines.append(t(isDemoMode ? "Demo Streams will stay active. You will need to choose a provider to leave demo mode."
                    : "OzOTV will disconnect. You can choose another provider or try Demo Streams."))
            }
            return lines.joined(separator: "\n")
        case .discard:
            return t("Discard unsaved provider details?")
        }
    }

    private func action(_ title: String, _ icon: String, primary: Bool = false, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(t(title), systemImage: icon)
                .font(.system(size: 23, weight: .semibold))
        }
        .buttonStyle(OzButtonStyle(variant: primary ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 17, verticalPadding: 12))
    }

    private func field(_ title: String, text: Binding<String>, url: Bool = false) -> some View {
        TextField(t(title), text: text)
            .font(.system(size: 25))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(url ? .URL : .default)
    }

    private func validationMessage(_ issue: SavedProviderIssue) -> some View {
        help(t(issue == .playlist ? "Enter a playlist link that starts with http:// or https://." : issue.rawValue), isError: true)
    }

    private func help(_ text: String, isError: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 22))
            .foregroundStyle(isError ? Color.orange : Color.white.opacity(0.72))
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct ProviderSwitchCounts: View {
    @Environment(\.appLanguage) private var lang
    let title: String
    let counts: [(label: String, count: Int)]
    var warning = false

    var body: some View {
        let visible = counts.filter { $0.count > 0 }
        if !visible.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.t(title, language: lang))
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(warning ? Color.orange : .white)
                    .accessibilityAddTraits(.isHeader)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 16) { metrics(visible) }
                    VStack(alignment: .leading, spacing: 6) { metrics(visible) }
                }
            }
        }
    }

    private func metrics(_ visible: [(label: String, count: Int)]) -> some View {
        ForEach(visible, id: \.label) { item in
            HStack(spacing: 7) {
                Text(item.count.formatted()).font(.system(size: 22, weight: .bold)).monospacedDigit()
                Text(L10n.t(item.label, language: lang)).font(.system(size: 21))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background((warning ? Color.orange : .white).opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .combine)
        }
    }
}

private struct ProviderSwitchResultCard: View {
    @Environment(\.appLanguage) private var lang
    @Environment(\.ozTheme) private var theme
    @State private var showDetails = false
    let summary: ProviderSwitchSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Label(L10n.t("Switch complete", language: lang), systemImage: "checkmark.circle.fill")
                .font(.system(size: 25, weight: .bold))
                .foregroundStyle(theme.accent)
                .accessibilityAddTraits(.isHeader)
            if summary.restoredFavouritesCount == 0 && summary.restoredHistoryCount == 0 {
                Text(L10n.t("No favourites or watch history on this provider yet.", language: lang))
                    .font(.system(size: 21))
                    .foregroundStyle(.secondary)
            } else {
                ProviderSwitchCounts(title: "Loaded for this provider", counts: [
                    ("Favourites", summary.restoredFavouritesCount), ("Watch History", summary.restoredHistoryCount)
                ])
            }
            ProviderSwitchCounts(title: "Kept", counts: [("Completed downloads", summary.keptLocalDownloadsCount)])
            ProviderSwitchCounts(title: "Cancelled", counts: [
                ("Download jobs", summary.cancelledActiveDownloadsCount), ("Programme reminders", summary.cancelledRemindersCount)
            ], warning: true)
            ProviderSwitchCounts(title: "Removed or reset", counts: [
                ("Unavailable saved items", summary.unavailableSavedItemCount),
                ("Channels removed from custom lists", summary.clearedCustomListChannelsCount),
                ("TV guide overrides", summary.clearedDirectEPGOverridesCount)
            ], warning: true)

            Button { showDetails.toggle() } label: {
                Label(L10n.t(showDetails ? "Hide switch details" : "Review all changes", language: lang),
                      systemImage: showDetails ? "chevron.up" : "chevron.down")
                    .font(.system(size: 22, weight: .semibold))
            }
            .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 12, horizontalPadding: 15, verticalPadding: 10))
            if showDetails {
                Text(L10n.t("Favourites and watch history stay with each provider.", language: lang))
                    .font(.system(size: 21))
                    .foregroundStyle(.secondary)
                ProviderSwitchCounts(title: "Saved for the previous provider", counts: [
                    ("Favourites", summary.previousFavouritesParkedCount), ("Watch History", summary.previousHistoryParkedCount)
                ])
                ProviderSwitchCounts(title: "Other resets", counts: [
                    ("Hidden Categories", summary.clearedHiddenCategoriesCount), ("Pinned categories", summary.clearedPinnedCategoriesCount),
                    ("Recent live channels", summary.clearedRecentLiveCount), ("New episode alerts", summary.clearedNewEpisodeAlertsCount),
                    ("Title reactions", summary.clearedTasteSignalsCount)
                ])
                if summary.clearedCustomListChannelsCount > 0 {
                    Text(L10n.t("Custom list names were kept.", language: lang))
                        .font(.system(size: 21))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(.black.opacity(0.23), in: RoundedRectangle(cornerRadius: 12))
        .focusSection()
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
    @State private var verifiedCurrentPIN: String?

    private var sanitizedPIN: String {
        String(pinInput.filter(\.isNumber).prefix(4))
    }

    /// Changing or removing an existing PIN requires proving knowledge of the current one first.
    private var requiresCurrentPINVerification: Bool {
        isConfiguring && existingPIN.count == 4 && verifiedCurrentPIN != existingPIN
    }

    private var isSettingNewPIN: Bool {
        isConfiguring && !requiresCurrentPINVerification
    }

    var body: some View {
        OzTVModalShell(
            style: .dialog(width: 680),
            title: L10n.t(isSettingNewPIN ? "Set 4-Digit PIN" : "Enter 4-Digit PIN", language: lang),
            onClose: { dismiss() }
        ) {
            VStack(alignment: .leading, spacing: 18) {
                SecureField(L10n.t("4-digit PIN", language: lang), text: $pinInput)
                    .font(.system(size: 30, weight: .bold, design: .monospaced))
#if !os(macOS)
                    .keyboardType(.numberPad)
#endif

                if let errorText {
                    Text(errorText)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(.orange)
                }

                HStack(spacing: 14) {
                    if isSettingNewPIN && existingPIN.count == 4 {
                        Button(L10n.t("Remove PIN", language: lang)) {
                            onRemovePIN()
                            dismiss()
                        }
                        .font(.system(size: 23, weight: .semibold))
                        .foregroundStyle(.orange)
                        .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 10))
                    }

                    Spacer()

                    Button(L10n.t("Confirm", language: lang)) {
                        let clean = sanitizedPIN
                        if requiresCurrentPINVerification {
                            if clean == existingPIN {
                                verifiedCurrentPIN = clean
                                errorText = nil
                            } else {
                                errorText = L10n.t("Incorrect PIN. Try again.", language: lang)
                            }
                            pinInput = ""
                        } else if isConfiguring {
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
                    .buttonStyle(OzButtonStyle(variant: .primary, cornerRadius: 14, horizontalPadding: 26, verticalPadding: 11))
                    .disabled(sanitizedPIN.count != 4)
                }
                .padding(.top, 4)
            }
        }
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
    @State private var calibrationRounds: [RecommendationEngine.CalibrationRound] = []
    @State private var calibrationRoundIndex: Int = 0
    @State private var isLoadingCalibrationRound = false
    @State private var calibrationTouchupNote: String? = nil

    private let totalCalibrationRounds = 3
    private var totalSteps: Int { isKidsProfile ? 2 : 5 }
    private var currentCalibrationRound: RecommendationEngine.CalibrationRound? {
        guard calibrationRounds.indices.contains(calibrationRoundIndex) else { return nil }
        return calibrationRounds[calibrationRoundIndex]
    }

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
    }

    private func finishAndSave() {
        if !isKidsProfile, step == 5, let current = currentCalibrationRound {
            _ = RecommendationEngine.applyCalibrationRoundFeedback(
                to: &draft,
                roundItems: current.items,
                categories: categories
            )
        }
        var finalProfile = draft
        finalProfile.hasCompletedOnboarding = true
        finalProfile.dismissedOnboardingBanner = true
        var seenLoved: Set<String> = []
        let allShown = calibrationRounds.flatMap(\.items)
        let lovedItems: [(section: LibrarySection, item: StreamItem)] = allShown
            .filter { finalProfile.lovedItemIDs.contains($0.id) && seenLoved.insert($0.id).inserted }
            .map { ($0.section, $0.item) }
        onSave(finalProfile, lovedItems)
        dismiss()
    }

    private func loadCalibrationRound(number roundNumber: Int) {
        let draftCopy = draft
        let items = libraryItems
        let cats = categories
        let hidden = hiddenCategoryKeys
        let excludedIDs = Set(calibrationRounds.prefix(max(0, roundNumber - 1)).flatMap(\.items).map(\.id))
        let total = totalCalibrationRounds
        isLoadingCalibrationRound = true
        Task {
            let batch = await Task.detached(priority: .userInitiated) {
                RecommendationEngine.calibrationBatch(
                    for: draftCopy,
                    roundIndex: roundNumber,
                    totalRounds: total,
                    excludingIDs: excludedIDs,
                    libraryItems: items,
                    categories: cats,
                    hiddenCategoryKeys: hidden,
                    limit: 12
                )
            }.value
            isLoadingCalibrationRound = false
            if batch.items.isEmpty && roundNumber > 1 {
                finishAndSave()
                return
            }
            if roundNumber - 1 < calibrationRounds.count {
                calibrationRounds[roundNumber - 1] = batch
            } else {
                calibrationRounds.append(batch)
            }
            calibrationRoundIndex = roundNumber - 1
            if step != 5 {
                withAnimation(.easeInOut(duration: 0.18)) { step = 5 }
            }
        }
    }

    private func advanceCalibrationRound() {
        guard !isLoadingCalibrationRound else { return }
        if let current = currentCalibrationRound {
            let note = RecommendationEngine.applyCalibrationRoundFeedback(
                to: &draft,
                roundItems: current.items,
                categories: categories
            )
            if !note.isEmpty {
                calibrationTouchupNote = "Round \(current.index): \(note)"
            }
        }
        let nextRoundNumber = calibrationRoundIndex + 2
        if nextRoundNumber <= totalCalibrationRounds {
            loadCalibrationRound(number: nextRoundNumber)
        } else {
            finishAndSave()
        }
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
            calibrationRounds = []
            calibrationRoundIndex = 0
            calibrationTouchupNote = nil
            loadCalibrationRound(number: 1)
        } else if step == 5 {
            advanceCalibrationRound()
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
                                .font(.system(size: 46, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                            Label(
                                isKidsProfile ? "\(t("Kids")) · \(profileName)" : profileName,
                                systemImage: isKidsProfile ? "figure.and.child.holdinghands" : "person.crop.circle.fill"
                            )
                            .font(.system(size: 25, weight: .bold, design: .rounded))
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
                                .font(.system(size: 25, weight: .semibold, design: .rounded))
                                .foregroundStyle(.white.opacity(0.68))
                                .padding(.leading, 8)
                        }
                    }

                    Spacer()

                    if step > 1 || draft.hasCompletedOnboarding {
                        Button(t("Save & Close")) {
                            finishAndSave()
                        }
                        .font(.system(size: 28, weight: .bold))
                        .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 24, verticalPadding: 12))
                    }

                    Button(t("Cancel")) {
                        dismiss()
                    }
                    .font(.system(size: 28, weight: .semibold))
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
                            if !isKidsProfile && step == 5 && calibrationRoundIndex > 0 {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    calibrationRoundIndex -= 1
                                }
                            } else {
                                withAnimation(.easeInOut(duration: 0.18)) { step -= 1 }
                            }
                        } label: {
                            Label(t("Back"), systemImage: "chevron.left")
                                .font(.system(size: 30, weight: .semibold))
                        }
                        .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 28, verticalPadding: 14))
                    }

                    Spacer()

                    if !isKidsProfile && step == 5 && calibrationRoundIndex + 1 < totalCalibrationRounds {
                        Button {
                            finishAndSave()
                        } label: {
                            Text(t("Skip & Approve"))
                                .font(.system(size: 29, weight: .semibold))
                        }
                        .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 28, verticalPadding: 14))
                        .disabled(isLoadingCalibrationRound)
                    }

                    Button {
                        advanceStep()
                    } label: {
                        HStack(spacing: 10) {
                            if isLoadingCalibrationRound {
                                ProgressView().tint(.white)
                            }
                            if !isKidsProfile && step == 5 {
                                let isLastRound = calibrationRoundIndex + 1 >= totalCalibrationRounds
                                Text(t(isLastRound ? "Approve & Finish" : "Next Mix"))
                                if !isLastRound {
                                    Image(systemName: "chevron.right")
                                }
                            } else {
                                Text(t(step < totalSteps ? "Next" : "Finish"))
                                if step < totalSteps {
                                    Image(systemName: "chevron.right")
                                }
                            }
                        }
                        .font(.system(size: 31, weight: .bold))
                    }
                    .buttonStyle(OzButtonStyle(variant: .primary, cornerRadius: 14, horizontalPadding: 40, verticalPadding: 14))
                    .disabled(isLoadingCalibrationRound)
                }
                .focusSection()
            }
            .padding(.horizontal, 80)
            .padding(.vertical, 46)
        }
        .onExitCommand {
            if !isKidsProfile && step == 5 && calibrationRoundIndex > 0 {
                withAnimation(.easeInOut(duration: 0.18)) {
                    calibrationRoundIndex -= 1
                }
            } else if step > 1 {
                withAnimation(.easeInOut(duration: 0.18)) { step -= 1 }
            } else {
                dismiss()
            }
        }
    }

    // MARK: Adult Step 1 — Languages, Audio/Sub & Format

    private var stepLanguagesAndFormatView: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 10) {
                Text(t("Content Languages"))
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: 4), spacing: 12) {
                    ForEach(RecommendationEngine.languageOptions) { opt in
                        let selected = draft.contentLanguages.contains(opt.id)
                        Button {
                            toggleValue(opt.id, in: &draft.contentLanguages)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 25))
                                Text(t(opt.titleKey))
                                    .font(.system(size: 25, weight: .semibold))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .frame(maxWidth: .infinity, minHeight: 38)
                        }
                        .buttonStyle(OzButtonStyle(variant: selected ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 18, verticalPadding: 11))
                    }
                }
            }
            .focusSection()

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(t("Countries & Regions"))
                        .font(.system(size: 30, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(t("Optional · prioritizes matching countries & hides others when tagged"))
                        .font(.system(size: 21, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.58))
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 5), spacing: 11) {
                    ForEach(RecommendationEngine.countryOptions) { opt in
                        let selected = draft.preferredCountries.contains(opt.id)
                        Button {
                            toggleValue(opt.id, in: &draft.preferredCountries)
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: selected ? "checkmark.circle.fill" : "mappin.and.ellipse")
                                    .font(.system(size: 22))
                                Text(t(opt.titleKey))
                                    .font(.system(size: 23, weight: .semibold))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .frame(maxWidth: .infinity, minHeight: 34)
                        }
                        .buttonStyle(OzButtonStyle(variant: selected ? .primary : .secondary, cornerRadius: 13, horizontalPadding: 15, verticalPadding: 9))
                    }
                }
            }
            .focusSection()

            HStack(alignment: .top, spacing: 36) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(t("Movies vs. TV Series"))
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    HStack(spacing: 12) {
                        ForEach([("balanced", "Balanced"), ("movies", "Mostly Movies"), ("series", "Mostly Series")], id: \.0) { code, label in
                            let selected = draft.contentMix == code
                            Button(t(label)) { draft.contentMix = code }
                                .font(.system(size: 24, weight: .semibold))
                                .buttonStyle(OzButtonStyle(variant: selected ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 18, verticalPadding: 10))
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text(t("Audio & Subtitles Style"))
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    HStack(spacing: 12) {
                        ForEach([("any", "No Preference"), ("subtitled", "Subtitled"), ("dubbed", "Dubbed")], id: \.0) { code, label in
                            let selected = draft.dubSubPreference == code
                            Button(t(label)) { draft.dubSubPreference = code }
                                .font(.system(size: 24, weight: .semibold))
                                .buttonStyle(OzButtonStyle(variant: selected ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 18, verticalPadding: 10))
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
                        .font(.system(size: 38, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(t("Click once to Love ❤️ · Click again to Never Show 🚫 · Click a third time to reset"))
                        .font(.system(size: 25))
                        .foregroundStyle(.white.opacity(0.70))
                }
                Spacer()
                HStack(spacing: 12) {
                    if !draft.genres.isEmpty {
                        Text("❤️ \(draft.genres.count)")
                            .font(.system(size: 25, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(theme.accent, in: Capsule())
                    }
                    if !draft.excludedGenres.isEmpty {
                        Text("🚫 \(draft.excludedGenres.count)")
                            .font(.system(size: 25, weight: .bold))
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
                                .font(.system(size: 36, weight: .semibold))
                                .foregroundStyle(isLoved ? .black : (isBlocked ? .red : .white))
                            Text(t(opt.titleKey))
                                .font(.system(size: 26, weight: .semibold))
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                            Text(isLoved ? t("Love") : (isBlocked ? t("Never") : " "))
                                .font(.system(size: 19, weight: .heavy))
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
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    HStack(spacing: 12) {
                        ForEach([(0.0, "Anything"), (6.5, "★ 6.5+ Solid"), (7.5, "★ 7.5+ Acclaimed")], id: \.0) { val, label in
                            let selected = abs(draft.minRating - val) < 0.05
                            Button(t(label)) { draft.minRating = val }
                                .font(.system(size: 25, weight: .semibold))
                                .buttonStyle(OzButtonStyle(variant: selected ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 13))
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text(t("Release Era"))
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    HStack(spacing: 12) {
                        ForEach([("all", "All Eras"), ("recent", "2021+ Latest"), ("modern", "2010s+"), ("classics", "Classics")], id: \.0) { code, label in
                            let selected = draft.preferredEra == code
                            Button(t(label)) {
                                draft.preferredEra = code
                                draft.recency = (code == "recent") ? "new" : "all"
                            }
                            .font(.system(size: 25, weight: .semibold))
                            .buttonStyle(OzButtonStyle(variant: selected ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 18, verticalPadding: 13))
                        }
                    }
                }
            }
            .focusSection()

            VStack(alignment: .leading, spacing: 14) {
                Text(t("Mood & Vibe"))
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 18), count: 3), spacing: 16) {
                    ForEach(RecommendationEngine.moodOptions) { opt in
                        let selected = draft.moods.contains(opt.id)
                        Button {
                            toggleValue(opt.id, in: &draft.moods)
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: selected ? "checkmark.circle.fill" : opt.icon)
                                    .font(.system(size: 30, weight: .semibold))
                                Text(t(opt.titleKey))
                                    .font(.system(size: 28, weight: .semibold))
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
                                .font(.system(size: 34, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                            Text(t("Click once to Boost ⭐ · Click again to Mute 🚫 · Third click resets"))
                                .font(.system(size: 24))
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
                                        .font(.system(size: 25, weight: .bold))
                                        .foregroundStyle(isBoosted ? .black : (isMuted ? .red : theme.accent))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(bucket.category.name)
                                            .font(.system(size: 24, weight: .semibold))
                                            .lineLimit(1)
                                        Text("\(bucket.itemCount) \(t(bucket.section.rawValue))")
                                            .font(.system(size: 18, weight: .medium))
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
                    .font(.system(size: 30, weight: .bold, design: .rounded))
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
                            .font(.system(size: 24, weight: .semibold))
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
        let round = currentCalibrationRound
        let roundItems = round?.items ?? []
        let roundLabel = "Round \((round?.index ?? 1)) / \(totalCalibrationRounds)"
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 12) {
                        Text(t(round?.title ?? "Calibrate Your Taste"))
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Text(roundLabel)
                            .font(.system(size: 21, weight: .heavy, design: .rounded))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 4)
                            .background(theme.accent, in: Capsule())
                        if let note = calibrationTouchupNote, !note.isEmpty {
                            Text(note)
                                .font(.system(size: 19, weight: .semibold, design: .rounded))
                                .foregroundStyle(.green)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 4)
                                .background(Color.green.opacity(0.16), in: Capsule())
                        }
                    }
                    Text("\(t(round?.subtitle ?? "Check if these picks match your taste")) · \(t("❤️ Love · 👎 Not for Me · Skip = Approve"))")
                        .font(.system(size: 23))
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1)
                }
                Spacer()
                HStack(spacing: 10) {
                    if !draft.lovedItemIDs.isEmpty {
                        Text("❤️ \(draft.lovedItemIDs.count)")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(theme.accent, in: Capsule())
                    }
                    if !draft.dislikedItemIDs.isEmpty {
                        Text("👎 \(draft.dislikedItemIDs.count)")
                            .font(.system(size: 24, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(Color.red.opacity(0.80), in: Capsule())
                    }
                }
            }

            if isLoadingCalibrationRound {
                VStack(spacing: 14) {
                    ProgressView().scaleEffect(1.3).tint(theme.accent)
                    Text(t("Tuning next mix from your feedback…"))
                        .font(.system(size: 25, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.75))
                }
                .frame(maxWidth: .infinity, minHeight: 420)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 22), count: 6), spacing: 22) {
                    ForEach(roundItems.prefix(12)) { rec in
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
                                    posterHeight: 230
                                )
                                .opacity(isDisliked ? 0.45 : 1.0)
                                if isLoved {
                                    Image(systemName: "heart.fill")
                                        .font(.system(size: 32, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(10)
                                        .background(Color.pink, in: Circle())
                                        .padding(10)
                                } else if isDisliked {
                                    Image(systemName: "hand.thumbsdown.fill")
                                        .font(.system(size: 30, weight: .bold))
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
                .padding(.vertical, 14)
                .padding(.horizontal, 12)
                .focusSection()
            }
        }
    }

    // MARK: Kids Profile 2-Step Flow

    private var stepKidsAgeAndLanguageView: some View {
        VStack(alignment: .leading, spacing: 28) {
            VStack(alignment: .leading, spacing: 14) {
                Text(t("Kids Age Group"))
                    .font(.system(size: 38, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                HStack(spacing: 16) {
                    ForEach([("3-6", "Ages 3–6"), ("7-9", "Ages 7–9"), ("10-12", "Ages 10–12"), ("all", "All Kids")], id: \.0) { code, label in
                        let selected = draft.kidsAgeBand == code
                        Button(t(label)) { draft.kidsAgeBand = code }
                            .font(.system(size: 29, weight: .bold))
                            .buttonStyle(OzButtonStyle(variant: selected ? .primary : .secondary, cornerRadius: 16, horizontalPadding: 28, verticalPadding: 18))
                    }
                }
            }
            .focusSection()

            VStack(alignment: .leading, spacing: 14) {
                Text(t("Content Languages"))
                    .font(.system(size: 34, weight: .bold, design: .rounded))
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
                            .font(.system(size: 28, weight: .semibold))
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
                .font(.system(size: 40, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 20), count: 3), spacing: 20) {
                ForEach(RecommendationEngine.kidsWorldOptions) { opt in
                    let selected = draft.kidsWorlds.contains(opt.id)
                    Button {
                        toggleValue(opt.id, in: &draft.kidsWorlds)
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: selected ? "checkmark.circle.fill" : opt.icon)
                                .font(.system(size: 34, weight: .bold))
                            Text(t(opt.titleKey))
                                .font(.system(size: 30, weight: .bold))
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
    let hasTasteProfile: Bool
    let tasteSummary: String
    let dismissedRecsCount: Int
    let onBack: () -> Void
    let onEditProvider: () -> Void
    let onToggleTVGuide: () -> Void
    var onCycleGlobalEPGOffset: (Int) -> Void = { _ in }
    let onManageProfiles: () -> Void
    let onConfigureTaste: () -> Void
    let onResetDismissedRecs: () -> Void
    let onConfigurePIN: () -> Void
    /// Runs the action immediately without a PIN, otherwise only after the current parental PIN is verified.
    let onRequireParentalPIN: (String, @escaping () -> Void) -> Void
    let onSignOutProvider: () -> Void
    let onRefreshLibrary: () async -> Void
    var lanSync: NearbyProviderSync? = nil
    var onSyncDevicesNow: () async -> Void = {}
    let onUnhideAllCategories: () -> Void
    let onClearWatchHistory: () -> Void
    var activeProfileName: String = "Main"
    var profiles: [UserProfile] = []
    var activeProfileID: String = UserProfile.defaultID
    var onSwitchProfile: (UserProfile) -> Void = { _ in }

    private enum Category: String, CaseIterable, Identifiable, Hashable {
        case providers, playback, audio, home, profiles, sync, about

        var id: String { rawValue }

        var titleKey: String {
            switch self {
            case .providers: return "Providers & TV Guide"
            case .playback: return "Playback"
            case .audio: return "Audio & Subtitles"
            case .home: return "Home & Appearance"
            case .profiles: return "Profiles & Parental"
            case .sync: return "Sync & Accounts"
            case .about: return "About & Legal"
            }
        }

        var icon: String {
            switch self {
            case .providers: return "server.rack"
            case .playback: return "play.rectangle.fill"
            case .audio: return "captions.bubble.fill"
            case .home: return "sparkles"
            case .profiles: return "person.2.fill"
            case .sync: return "arrow.triangle.2.circlepath.circle.fill"
            case .about: return "info.circle.fill"
            }
        }

        var helpKey: String {
            switch self {
            case .providers: return "Manage providers, library refresh, the TV Guide and categories."
            case .playback: return "Buffering, skipping, auto-play and volume behaviour for every stream."
            case .audio: return "Preferred track languages and how subtitles look."
            case .home: return "Start screen, Discover, Top Shelf, language and accent colour."
            case .profiles: return "Family profiles, parental controls and watch history."
            case .sync: return "Keep profiles, history and settings in sync across your devices and Trakt."
            case .about: return "Version information, legal notices and reset."
            }
        }
    }

    /// Raw values double as the focus identifier of the row that opens each page.
    private enum Page: String, Hashable {
        case autoRefresh, tvGuide, epgOffset, categories, sortOrder
        case liveBuffer, skipInterval
        case preferredAudio, preferredSubtitles, subtitleStyle, subtitleSize, subtitleColor, subtitleBackground
        case startScreen, discover, topShelf, topShelfStyle, topShelfContent, appLanguage
        case parental, movieRating

        var titleKey: String {
            switch self {
            case .autoRefresh: return "Auto-Refresh"
            case .tvGuide: return "TV Guide"
            case .epgOffset: return "Global Time Shift (All Providers)"
            case .categories: return "Categories"
            case .sortOrder: return "Default Sort"
            case .liveBuffer: return "Live Buffer"
            case .skipInterval: return "Skip Interval"
            case .preferredAudio: return "Preferred Audio"
            case .preferredSubtitles: return "Preferred Subtitles"
            case .subtitleStyle: return "Subtitle Style"
            case .subtitleSize: return "Text Size"
            case .subtitleColor: return "Color"
            case .subtitleBackground: return "Background"
            case .startScreen: return "Open App To"
            case .discover: return "Discover"
            case .topShelf: return "Top Shelf"
            case .topShelfStyle: return "Layout Style"
            case .topShelfContent: return "Content"
            case .appLanguage: return "App Language"
            case .parental: return "Parental Controls"
            case .movieRating: return "Movie Rating Limit"
            }
        }
    }

    private enum Focus: Hashable {
        case category(Category)
        case row(String)
    }

    private enum Confirmation: String, Identifiable {
        case signOut, clearHistory, resetAll
        var id: String { rawValue }
    }

    private struct PickerOption: Identifiable {
        let id: String
        let title: String
        var detail: String? = nil
    }

    private struct PickerSpec {
        let options: [PickerOption]
        let selectedID: String
        let apply: (String) -> Void
    }

    private static let languageCodes = ["ar", "en", "fr", "es", "de", "tr"]
    private static let accentThemes = ["cyan", "crimson", "amber", "emerald"]
    private static let canvasColor = Color(red: 0.035, green: 0.045, blue: 0.075)
    private static let paneColor = Color(red: 0.065, green: 0.085, blue: 0.13)
    private static let destructiveColor = Color(red: 1.0, green: 0.45, blue: 0.42)

    @State private var selectedCategory: Category = .providers
    @State private var pageStack: [Page] = []
    @State private var feedbackMessage: String?
    @State private var feedbackTask: Task<Void, Never>?
    @State private var showTraktSheet = false
    @State private var showEPGPacksSheet = false
    @State private var pendingConfirmation: Confirmation?
    @State private var isRepositioningFocus = false
    @FocusState private var focus: Focus?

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

    // MARK: - Labels

    private func languageLabel(_ code: String) -> String {
        switch code {
        case "off": return t("Off")
        case "ar": return t("Arabic")
        case "en": return t("English")
        case "fr": return t("French")
        case "es": return t("Spanish")
        case "de": return t("German")
        case "tr": return t("Turkish")
        default: return t("System Default")
        }
    }

    private func appLanguageLabel(_ code: String) -> String {
        let selected = AppLanguage(rawValue: code) ?? .system
        return selected == .system ? t("System Default") : selected.displayName
    }

    private func cachingLabel(_ ms: Int) -> String {
        switch ms {
        case 600: return t("Low Latency (0.6s)")
        case 1500: return t("Balanced (1.5s)")
        case 3000: return t("Stable (3.0s)")
        case 5000: return t("Max Stability (5.0s)")
        default: return String(format: "%.1fs", Double(max(ms, 0)) / 1000.0)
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
        case "amber": return t("Amber")
        case "emerald": return t("Emerald")
        default: return t("Cyan")
        }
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
        case 24: return t("Daily (24h)")
        case 72: return t("Every 3 Days")
        case 168: return t("Weekly")
        case let h where h < 0: return t("Manual")
        default: return "\(hours)h"
        }
    }

    private func subtitleSizeLabel(_ raw: String) -> String {
        switch raw {
        case "small": return t("Small")
        case "large": return t("Large")
        default: return t("Medium")
        }
    }

    private func subtitleColorLabel(_ raw: String) -> String {
        switch raw {
        case "yellow": return t("Yellow")
        case "cyan": return t("Cyan")
        case "green": return t("Green")
        default: return t("White")
        }
    }

    private func subtitleBackgroundLabel(_ opacity: Int) -> String {
        switch opacity {
        case let o where o <= 0: return t("None")
        case 128: return "50%"
        case 204: return "80%"
        default: return "\(Int((Double(opacity) / 255.0 * 100).rounded()))%"
        }
    }

    private func topShelfStyleLabel(_ raw: String) -> String {
        t(raw == "poster" ? "Up Next Shelf" : "Cinematic Spotlight")
    }

    private func topShelfContentLabel(_ raw: String) -> String {
        t(raw == "personal" ? "My History & Favourites Only" : "Adaptive (Up Next, Picks & Live)")
    }

    private func relativeLabel(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: lang.localeIdentifier)
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: .now)
    }

    private var activeProviderName: String {
        credentials.isComplete ? SavedProviderProfile.defaultName(for: credentials) : t("Not Set Up")
    }

    private var refreshValue: String {
        if isRefreshingLibrary { return t("Refreshing…") }
        guard let lastLibrarySyncDate else { return t("Never") }
        return relativeLabel(lastLibrarySyncDate)
    }

    private func syncStatus(_ lanSync: NearbyProviderSync) -> String {
        if lanSync.isSyncing { return t("Syncing…") }
        if let last = lanSync.lastSyncedAt {
            let who = lanSync.lastSyncedPeerName.map { " · \($0)" } ?? ""
            return "\(relativeLabel(last))\(who)"
        }
        let peers = lanSync.companionTVPeers.count
        return peers > 0 ? "\(peers) \(t("Nearby"))" : t("Sync Now")
    }

    // MARK: - Navigation

    private var currentPage: Page? { pageStack.last }

    private func firstRowID(for category: Category) -> String {
        switch category {
        case .providers: return "providers"
        case .playback: return Page.liveBuffer.rawValue
        case .audio: return Page.preferredAudio.rawValue
        case .home: return Page.startScreen.rawValue
        case .profiles: return "manageProfiles"
        case .sync: return lanSync != nil ? "syncNow" : "trakt"
        case .about: return "resetAll"
        }
    }

    private func entryRowID(for page: Page) -> String {
        if let spec = pickerSpec(for: page) {
            return "opt.\(spec.selectedID)"
        }
        switch page {
        case .tvGuide: return "tvGuideToggle"
        case .categories: return Page.sortOrder.rawValue
        case .subtitleStyle: return Page.subtitleSize.rawValue
        case .discover: return "showDiscover"
        case .topShelf: return Page.topShelfStyle.rawValue
        case .parental: return "pin"
        default: return firstRowID(for: selectedCategory)
        }
    }

    private var detailEntryRowID: String {
        if let currentPage { return entryRowID(for: currentPage) }
        return firstRowID(for: selectedCategory)
    }

    /// Moves focus to a detail row after the pane re-renders; transient sidebar hits during the swap must not switch category.
    private func focusRow(_ id: String) {
        isRepositioningFocus = true
        DispatchQueue.main.async {
            focus = .row(id)
            DispatchQueue.main.async {
                isRepositioningFocus = false
            }
        }
    }

    private func push(_ page: Page) {
        withAnimation(.easeInOut(duration: 0.18)) {
            pageStack.append(page)
        }
        focusRow(entryRowID(for: page))
    }

    private func popPage() {
        guard let page = pageStack.last else { return }
        withAnimation(.easeInOut(duration: 0.18)) {
            _ = pageStack.removeLast()
        }
        focusRow(page.rawValue)
    }

    /// A focused sidebar item always shows that category's first level, so Menu from the sidebar can exit directly.
    private func handleFocusChange(_ newValue: Focus?) {
        guard !isRepositioningFocus,
              case .category(let category)? = newValue,
              category != selectedCategory || !pageStack.isEmpty else { return }
        withAnimation(.easeInOut(duration: 0.18)) {
            selectedCategory = category
            pageStack = []
        }
    }

    /// Menu: pop sub-page → return focus to the sidebar → leave Settings.
    private func handleExitCommand() {
        if !pageStack.isEmpty {
            popPage()
        } else if case .row(_)? = focus {
            focus = .category(selectedCategory)
        } else {
            onBack()
        }
    }

    private func showFeedback(_ message: String) {
        feedbackTask?.cancel()
        withAnimation(.easeOut(duration: 0.18)) { feedbackMessage = message }
        feedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.25)) { feedbackMessage = nil }
        }
    }

    // MARK: - Body

    var body: some View {
        ZStack {
            Self.canvasColor.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 24) {
                headerBar
                HStack(alignment: .top, spacing: 36) {
                    sidebar
                    detailPane
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
            .padding(.horizontal, 64)
            .padding(.top, 28)
            .padding(.bottom, 36)
        }
        .defaultFocus($focus, .category(.providers))
        .onAppear {
            DispatchQueue.main.async {
                focus = .category(selectedCategory)
            }
        }
        .onDisappear {
            feedbackTask?.cancel()
        }
        .onChange(of: focus) { _, newValue in
            handleFocusChange(newValue)
        }
        .onExitCommand {
            handleExitCommand()
        }
        .alert(
            confirmationTitle,
            isPresented: Binding(
                get: { pendingConfirmation != nil },
                set: { if !$0 { pendingConfirmation = nil } }
            ),
            presenting: pendingConfirmation
        ) { action in
            Button(confirmationButtonTitle(action), role: .destructive) {
                performConfirmed(action)
            }
            Button(t("Cancel"), role: .cancel) {}
        } message: { action in
            Text(confirmationMessage(action))
        }
        .fullScreenCover(isPresented: $showTraktSheet) {
            TraktSettingsSheet()
                .environment(\.ozTheme, theme)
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

    private var headerBar: some View {
        HStack(alignment: .firstTextBaseline, spacing: 18) {
            Text(t("Settings"))
                .font(.system(size: 46, weight: .bold, design: .rounded))
                .foregroundStyle(.white)

            Text(breadcrumb)
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.50))
                .lineLimit(1)

            Spacer(minLength: 20)

            if let feedbackMessage {
                Label(feedbackMessage, systemImage: "checkmark.circle.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(theme.accent)
                    .lineLimit(1)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 8)
                    .background(theme.accent.opacity(0.14), in: Capsule())
                    .transition(.opacity)
            }
        }
    }

    private var breadcrumb: String {
        var parts = [t(selectedCategory.titleKey)]
        parts.append(contentsOf: pageStack.map { t($0.titleKey) })
        return "›  " + parts.joined(separator: "  ›  ")
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Category.allCases.filter { $0 != .about }) { category in
                sidebarButton(category)
            }
            Spacer(minLength: 18)
            sidebarButton(.about)
        }
        .frame(width: 430)
        .frame(maxHeight: .infinity, alignment: .top)
        .focusSection()
        .defaultFocus($focus, .category(selectedCategory), priority: .userInitiated)
    }

    private func sidebarButton(_ category: Category) -> some View {
        let isSelected = category == selectedCategory
        let isFocused = focus == .category(category)
        return Button {
            focus = .row(detailEntryRowID)
        } label: {
            HStack(spacing: 18) {
                Image(systemName: category.icon)
                    .font(.system(size: 27, weight: .semibold))
                    .foregroundStyle(isSelected || isFocused ? theme.accent : .white.opacity(0.62))
                    .frame(width: 40)
                Text(t(category.titleKey))
                    .font(.system(size: 28, weight: isSelected ? .bold : .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                if isSelected && !isFocused {
                    Capsule()
                        .fill(theme.accent)
                        .frame(width: 5, height: 30)
                        .offset(x: -14)
                }
            }
        }
        .buttonStyle(OzButtonStyle(variant: isSelected ? .secondary : .subtle, cornerRadius: 16, horizontalPadding: 22, verticalPadding: 16, focusScale: 1.02))
        .focused($focus, equals: .category(category))
        .accessibilityIdentifier("tv.settings.category.\(category.rawValue)")
    }

    // MARK: - Detail Pane

    private var detailPane: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                Image(systemName: selectedCategory.icon)
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(theme.accent)
                Text(t(currentPage?.titleKey ?? selectedCategory.titleKey))
                    .font(.system(size: 34, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }

            ScrollView(.vertical) {
                detailContent
                    .padding(.horizontal, 8)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .focusSection()
            .defaultFocus($focus, .row(detailEntryRowID), priority: .userInitiated)

            helpFooter
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(Self.paneColor.opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 26, style: .continuous)
                        .stroke(Color.white.opacity(0.09), lineWidth: 1.2)
                )
        )
    }

    private var detailContent: AnyView {
        if let currentPage {
            if let spec = pickerSpec(for: currentPage) {
                return AnyView(pickerContent(currentPage, spec: spec))
            }
            return subPageContent(currentPage)
        }
        switch selectedCategory {
        case .providers: return AnyView(providersRoot)
        case .playback: return AnyView(playbackRoot)
        case .audio: return AnyView(audioRoot)
        case .home: return AnyView(homeRoot)
        case .profiles: return AnyView(profilesRoot)
        case .sync: return AnyView(syncRoot)
        case .about: return AnyView(aboutRoot)
        }
    }

    private var helpFooter: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "info.circle")
                .font(.system(size: 25, weight: .semibold))
                .foregroundStyle(theme.accent)
            Text(helpText)
                .font(.system(size: 23, weight: .medium))
                .foregroundStyle(.white.opacity(0.70))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(0.05))
        )
        .accessibilityIdentifier("tv.settings.help")
    }

    private var helpText: String {
        switch focus {
        case .category(let category)?:
            return t(category.helpKey)
        case .row(let id)?:
            if id.hasPrefix("opt."), let currentPage {
                return rowHelp(currentPage.rawValue)
            }
            return rowHelp(id)
        case nil:
            return t(selectedCategory.helpKey)
        }
    }

    private func rowHelp(_ id: String) -> String {
        switch id {
        case "providers": return t("Switch, add, edit or remove IPTV providers.")
        case "refresh": return t("Re-download channels, movies and series from your provider now.")
        case Page.autoRefresh.rawValue: return t("How often OzOTV re-downloads your provider catalog.")
        case Page.tvGuide.rawValue: return t("TV Guide, extra guide sources and time shift.")
        case Page.categories.rawValue: return t("Default sort order and hidden categories.")
        case "signOut": return t("Disconnects the active provider from this Apple TV.")
        case "tvGuideToggle": return t("Show schedules and Catch-Up in Live when available.")
        case "guideSources": return t("Optional public feeds fill gaps without replacing your main guide.")
        case Page.epgOffset.rawValue: return t("Shift guide schedules for all providers if times look offset.")
        case Page.sortOrder.rawValue: return t("Default order for Movies and Series inside categories.")
        case "hiddenCategories": return t("Restore all categories hidden via long-press.")
        case Page.liveBuffer.rawValue: return t("Increase if live channels stutter; lower for faster channel changes.")
        case "autoPlayNext": return t("Automatically start the next episode in the final seconds.")
        case Page.skipInterval.rawValue: return t("Jump size for the player's skip buttons.")
        case "evenOutVolume": return t("Levels loud and quiet channels for comfortable night viewing.")
        case "dataSaver":
            return settings.lowDataMode == "cellular"
                ? t("Auto: only active on Low Data networks. Select to keep Data Saver always on.")
                : t("Prefers lower-quality streams and caps bitrate to save bandwidth.")
        case Page.preferredAudio.rawValue: return t("Automatically selects a matching audio track when available.")
        case Page.preferredSubtitles.rawValue: return t("Default subtitle track selection on playback start.")
        case Page.subtitleStyle.rawValue: return t("Text size, colour and background of subtitles.")
        case Page.subtitleSize.rawValue, Page.subtitleColor.rawValue, Page.subtitleBackground.rawValue:
            return t("Preview updates as you move through the options.")
        case "rememberTracks": return t("Remember the audio and subtitle language you pick in the player.")
        case Page.startScreen.rawValue: return t("Choose which screen opens when OzOTV launches.")
        case Page.discover.rawValue: return t("Personal picks, Taste Studio and dismissed recommendations.")
        case "showDiscover": return t("Show the Discover tab with personal recommendations.")
        case "tasteStudio": return "\(activeProfileName) · \(tasteSummary)"
        case "resetNotInterested": return t("Bring back titles you marked as Not Interested.")
        case Page.topShelf.rawValue: return t("Choose how OzOTV appears on the Apple TV Home Screen.")
        case Page.topShelfStyle.rawValue: return t("Choose Apple TV Home Screen banner layout.")
        case Page.topShelfContent.rawValue: return t("Choose what appears on the Apple TV Home Screen.")
        case Page.appLanguage.rawValue: return t("Switch interface language immediately (Arabic enables right-to-left layout).")
        case "manageProfiles": return t("Add, edit or switch family profiles and Kids Mode.")
        case "askWhosWatching": return t("Show the profile picker when OzOTV starts.")
        case Page.parental.rawValue: return t("PIN protection and movie rating limits.")
        case "pin": return t("Require a 4-digit PIN to unhide categories or play restricted movies.")
        case Page.movieRating.rawValue: return t("Require PIN before playing movies above this certification.")
        case "clearHistory": return t("Clear recently watched titles and Top Shelf history.")
        case "syncNow":
            if let summary = lanSync?.lastSyncSummary, !summary.isEmpty { return summary }
            let peers = lanSync?.companionTVPeers.map(\.name) ?? []
            return peers.isEmpty
                ? t("Syncs profiles, taste, watched history & settings via iPhone, Wi-Fi & iCloud")
                : "\(t("Nearby")): \(peers.joined(separator: ", "))"
        case "autoSync": return t("When on, devices exchange profiles, history and settings every 15 minutes.")
        case "trakt": return t("Auto-scrobble movies and episodes to your Trakt account")
        case "resetAll": return t("Restore every setting to its default. Parental PIN is kept.")
        default:
            if id.hasPrefix("accent.") {
                return t("Customize highlight borders and primary buttons across the app")
            }
            return t(selectedCategory.helpKey)
        }
    }

    // MARK: - Category Roots

    private var providersRoot: some View {
        let guideAvailable = !store.isDemoMode && credentials.isComplete
        let guideEnabled = store.isTVGuideEnabled(for: credentials)
        let sortLabel = t(settings.defaultSortAlphabetically ? "A–Z" : "Provider Order")
        return VStack(spacing: 12) {
            navRow("providers", title: t("Providers"), value: activeProviderName) {
                onEditProvider()
            }
            navRow("refresh", title: t("Refresh Library Now"), value: refreshValue, showsChevron: false, disabled: !credentials.isComplete) {
                guard !isRefreshingLibrary else { return }
                Task {
                    await onRefreshLibrary()
                    showFeedback(t("Library refreshed"))
                }
            }
            navRow(Page.autoRefresh.rawValue, title: t("Auto-Refresh"), value: libraryRefreshLabel(settings.libraryRefreshHours)) {
                push(.autoRefresh)
            }
            navRow(
                Page.tvGuide.rawValue,
                title: t("TV Guide"),
                value: guideAvailable ? t(guideEnabled ? "On" : "Off") : t("Unavailable"),
                disabled: !guideAvailable
            ) {
                push(.tvGuide)
            }
            navRow(
                Page.categories.rawValue,
                title: t("Categories"),
                value: hiddenCategoriesCount > 0 ? "\(sortLabel) · \(hiddenCategoriesCount) \(t("Hidden"))" : sortLabel
            ) {
                push(.categories)
            }
            if credentials.isComplete {
                navRow("signOut", title: t("Sign Out of Provider"), destructive: true, showsChevron: false) {
                    pendingConfirmation = .signOut
                }
            }
        }
    }

    private var playbackRoot: some View {
        VStack(spacing: 12) {
            navRow(Page.liveBuffer.rawValue, title: t("Live Buffer"), value: cachingLabel(settings.liveCachingMs)) {
                push(.liveBuffer)
            }
            toggleRow("autoPlayNext", title: t("Auto-Play Next Episode"), isOn: settings.autoPlayNextEpisode) {
                settings.autoPlayNextEpisode.toggle()
            }
            navRow(Page.skipInterval.rawValue, title: t("Skip Interval"), value: "\(settings.skipStepSeconds)s") {
                push(.skipInterval)
            }
            toggleRow("evenOutVolume", title: t("Even Out Volume"), isOn: settings.audioNormalization) {
                settings.audioNormalization.toggle()
            }
            toggleRow(
                "dataSaver",
                title: t("Data Saver"),
                isOn: settings.lowDataMode == "on",
                valueOverride: settings.lowDataMode == "cellular" ? t("Auto") : nil
            ) {
                settings.lowDataMode = settings.lowDataMode == "on" ? "off" : "on"
            }
        }
    }

    private var audioRoot: some View {
        VStack(spacing: 12) {
            navRow(Page.preferredAudio.rawValue, title: t("Preferred Audio"), value: languageLabel(settings.preferredAudioLanguage)) {
                push(.preferredAudio)
            }
            navRow(Page.preferredSubtitles.rawValue, title: t("Preferred Subtitles"), value: languageLabel(settings.preferredSubtitleLanguage)) {
                push(.preferredSubtitles)
            }
            navRow(
                Page.subtitleStyle.rawValue,
                title: t("Subtitle Style"),
                value: "\(subtitleSizeLabel(settings.subtitleSize)) · \(subtitleColorLabel(settings.subtitleColor))"
            ) {
                push(.subtitleStyle)
            }
            toggleRow("rememberTracks", title: t("Remember Track Languages"), isOn: settings.rememberTrackLanguages) {
                settings.rememberTrackLanguages.toggle()
            }
        }
    }

    private var homeRoot: some View {
        VStack(spacing: 12) {
            navRow(Page.startScreen.rawValue, title: t("Open App To"), value: startScreenLabel(settings.startScreen)) {
                push(.startScreen)
            }
            navRow(Page.discover.rawValue, title: t("Discover"), value: t(settings.showSmartRecommendations ? "On" : "Off")) {
                push(.discover)
            }
            navRow(Page.topShelf.rawValue, title: t("Top Shelf"), value: topShelfStyleLabel(settings.topShelfStyle)) {
                push(.topShelf)
            }
            navRow(Page.appLanguage.rawValue, title: t("App Language"), value: appLanguageLabel(settings.appLanguage)) {
                push(.appLanguage)
            }
            accentSwatchRow
        }
    }

    private var profilesRoot: some View {
        VStack(spacing: 12) {
            navRow("manageProfiles", title: t("Manage Profiles"), value: activeProfileName) {
                onManageProfiles()
            }
            if profiles.count > 1 {
                toggleRow("askWhosWatching", title: t("Ask Who's Watching"), isOn: settings.showProfilePickerOnLaunch) {
                    settings.showProfilePickerOnLaunch.toggle()
                }
            }
            navRow(Page.parental.rawValue, title: t("Parental Controls"), value: t(settings.hasParentalPIN ? "PIN On" : "Off")) {
                push(.parental)
            }
            navRow(
                "clearHistory",
                title: t("Clear Watch History"),
                value: watchHistoryCount > 0 ? "\(watchHistoryCount)" : t("Empty"),
                destructive: watchHistoryCount > 0,
                showsChevron: false,
                disabled: watchHistoryCount == 0
            ) {
                pendingConfirmation = .clearHistory
            }
        }
    }

    private var syncRoot: some View {
        VStack(spacing: 12) {
            if let lanSync {
                navRow("syncNow", title: t("Sync Now"), value: syncStatus(lanSync), showsChevron: false) {
                    guard !lanSync.isSyncing else { return }
                    Task {
                        await onSyncDevicesNow()
                        if let summary = lanSync.lastSyncSummary, !summary.isEmpty {
                            showFeedback(summary)
                        }
                    }
                }
                toggleRow("autoSync", title: t("Auto-Sync"), isOn: settings.deviceSyncIntervalMinutes >= 0) {
                    settings.deviceSyncIntervalMinutes = settings.deviceSyncIntervalMinutes >= 0 ? -1 : 15
                }
            }
            navRow("trakt", title: t("Trakt.tv Sync"), value: t(TraktConfigStore.load().isReady ? "Connected" : "Off")) {
                showTraktSheet = true
            }
        }
    }

    private var aboutRoot: some View {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 8) {
                Text("OzOTV  •  \(tf("Version {1} ({2})", version, build))")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Text(t("OzOTV is a media player only and does not provide channels, playlists, or subscriptions."))
                    .font(.system(size: 23))
                    .foregroundStyle(.white.opacity(0.62))
                    .fixedSize(horizontal: false, vertical: true)
                Text(t("Powered by VLCKit (LGPLv2.1+)"))
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.white.opacity(0.48))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 26)
            .padding(.vertical, 20)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.white.opacity(0.04))
            )

            navRow("resetAll", title: t("Reset All Settings"), destructive: true, showsChevron: false) {
                pendingConfirmation = .resetAll
            }
        }
    }

    // MARK: - Sub-Pages

    private func subPageContent(_ page: Page) -> AnyView {
        switch page {
        case .tvGuide:
            let guideEnabled = store.isTVGuideEnabled(for: credentials)
            return AnyView(VStack(spacing: 12) {
                toggleRow("tvGuideToggle", title: t("TV Guide for This Provider"), isOn: guideEnabled) {
                    onToggleTVGuide()
                }
                if guideEnabled {
                    navRow("guideSources", title: t("Guide Sources"), value: t("Open")) {
                        showEPGPacksSheet = true
                    }
                    navRow(Page.epgOffset.rawValue, title: t("Global Time Shift (All Providers)"), value: EPGOffsetFormatter.label(forMinutes: credentials.epgOffsetMinutes)) {
                        push(.epgOffset)
                    }
                }
            })
        case .categories:
            return AnyView(VStack(spacing: 12) {
                navRow(Page.sortOrder.rawValue, title: t("Default Sort"), value: t(settings.defaultSortAlphabetically ? "A–Z" : "Provider Order")) {
                    push(.sortOrder)
                }
                navRow(
                    "hiddenCategories",
                    title: t("Hidden Categories"),
                    value: hiddenCategoriesCount > 0 ? tf("Unhide All ({1})", "\(hiddenCategoriesCount)") : t("None Hidden"),
                    showsChevron: false,
                    disabled: hiddenCategoriesCount == 0
                ) {
                    onRequireParentalPIN("unhideAllCategories") {
                        onUnhideAllCategories()
                        showFeedback(t("All categories unhidden"))
                        focusRow(Page.sortOrder.rawValue)
                    }
                }
            })
        case .subtitleStyle:
            return AnyView(VStack(spacing: 12) {
                subtitlePreview(size: settings.subtitleSize, color: settings.subtitleColor, background: settings.subtitleBackgroundOpacity)
                    .padding(.bottom, 6)
                navRow(Page.subtitleSize.rawValue, title: t("Text Size"), value: subtitleSizeLabel(settings.subtitleSize)) {
                    push(.subtitleSize)
                }
                navRow(Page.subtitleColor.rawValue, title: t("Color"), value: subtitleColorLabel(settings.subtitleColor)) {
                    push(.subtitleColor)
                }
                navRow(Page.subtitleBackground.rawValue, title: t("Background"), value: subtitleBackgroundLabel(settings.subtitleBackgroundOpacity)) {
                    push(.subtitleBackground)
                }
            })
        case .discover:
            return AnyView(VStack(spacing: 12) {
                toggleRow("showDiscover", title: t("Show Discover Tab"), isOn: settings.showSmartRecommendations) {
                    settings.showSmartRecommendations.toggle()
                }
                if settings.showSmartRecommendations {
                    navRow("tasteStudio", title: t("Taste Studio"), value: t(hasTasteProfile ? "Update" : "Set Up")) {
                        onConfigureTaste()
                    }
                }
                if dismissedRecsCount > 0 {
                    navRow("resetNotInterested", title: t("Reset Not Interested"), value: "\(dismissedRecsCount)", showsChevron: false) {
                        onResetDismissedRecs()
                        showFeedback(t("Reset Not Interested"))
                        focusRow("showDiscover")
                    }
                }
            })
        case .topShelf:
            return AnyView(VStack(spacing: 12) {
                navRow(Page.topShelfStyle.rawValue, title: t("Layout Style"), value: topShelfStyleLabel(settings.topShelfStyle)) {
                    push(.topShelfStyle)
                }
                if settings.showSmartRecommendations {
                    navRow(Page.topShelfContent.rawValue, title: t("Content"), value: topShelfContentLabel(settings.topShelfContent)) {
                        push(.topShelfContent)
                    }
                }
            })
        case .parental:
            return AnyView(VStack(spacing: 12) {
                navRow("pin", title: t("Parental PIN"), value: t(settings.hasParentalPIN ? "Change / Remove" : "Set PIN")) {
                    onConfigurePIN()
                }
                if settings.hasParentalPIN {
                    navRow(Page.movieRating.rawValue, title: t("Movie Rating Limit"), value: movieRatingLimitLabel(settings.maxMovieRating)) {
                        onRequireParentalPIN("movieRating") {
                            push(.movieRating)
                        }
                    }
                }
            })
        default:
            return AnyView(EmptyView())
        }
    }

    // MARK: - Explicit Pickers

    private func withCustom(_ options: [PickerOption], current: String, label: String) -> [PickerOption] {
        guard !options.contains(where: { $0.id == current }) else { return options }
        return options + [PickerOption(id: current, title: label, detail: t("Current"))]
    }

    private func pickerSpec(for page: Page) -> PickerSpec? {
        switch page {
        case .autoRefresh:
            let current = String(settings.libraryRefreshHours)
            let base = [0, 24, 168, -1].map { PickerOption(id: String($0), title: libraryRefreshLabel($0)) }
            return PickerSpec(
                options: withCustom(base, current: current, label: libraryRefreshLabel(settings.libraryRefreshHours)),
                selectedID: current
            ) { id in
                settings.libraryRefreshHours = Int(id) ?? 24
            }
        case .epgOffset:
            let current = String(credentials.epgOffsetMinutes)
            let base = EPGOffsetFormatter.standardMinuteOptions.map {
                PickerOption(id: String($0), title: EPGOffsetFormatter.label(forMinutes: $0))
            }
            return PickerSpec(
                options: withCustom(base, current: current, label: EPGOffsetFormatter.label(forMinutes: credentials.epgOffsetMinutes)),
                selectedID: current
            ) { id in
                let minutes = Int(id) ?? 0
                if minutes != credentials.epgOffsetMinutes {
                    onCycleGlobalEPGOffset(minutes)
                }
            }
        case .sortOrder:
            return PickerSpec(
                options: [
                    PickerOption(id: "provider", title: t("Provider Order")),
                    PickerOption(id: "az", title: t("A–Z"))
                ],
                selectedID: settings.defaultSortAlphabetically ? "az" : "provider"
            ) { id in
                settings.defaultSortAlphabetically = id == "az"
            }
        case .liveBuffer:
            let current = String(settings.liveCachingMs)
            let base = [
                PickerOption(id: "600", title: t("Low Latency (0.6s)")),
                PickerOption(id: "1500", title: "\(t("Balanced (1.5s)")) · \(t("Recommended"))"),
                PickerOption(id: "3000", title: t("Stable (3.0s)")),
                PickerOption(id: "5000", title: t("Max Stability (5.0s)"))
            ]
            return PickerSpec(
                options: withCustom(base, current: current, label: cachingLabel(settings.liveCachingMs)),
                selectedID: current
            ) { id in
                settings.liveCachingMs = Int(id) ?? 1500
            }
        case .skipInterval:
            let current = String(settings.skipStepSeconds)
            let base = [15, 30, 60, 120].map { PickerOption(id: String($0), title: "\($0)s") }
            return PickerSpec(
                options: withCustom(base, current: current, label: "\(settings.skipStepSeconds)s"),
                selectedID: current
            ) { id in
                settings.skipStepSeconds = Int(id) ?? 60
            }
        case .preferredAudio:
            let options = [PickerOption(id: "system", title: t("System Default"))]
                + Self.languageCodes.map { PickerOption(id: $0, title: languageLabel($0)) }
            return PickerSpec(
                options: options,
                selectedID: settings.preferredAudioLanguage
            ) { id in
                settings.preferredAudioLanguage = id
            }
        case .preferredSubtitles:
            let options = [
                PickerOption(id: "off", title: t("Off")),
                PickerOption(id: "system", title: t("System Default"))
            ] + Self.languageCodes.map { PickerOption(id: $0, title: languageLabel($0)) }
            return PickerSpec(
                options: options,
                selectedID: settings.preferredSubtitleLanguage
            ) { id in
                settings.preferredSubtitleLanguage = id
            }
        case .subtitleSize:
            return PickerSpec(
                options: ["small", "medium", "large"].map { PickerOption(id: $0, title: subtitleSizeLabel($0)) },
                selectedID: settings.subtitleSize
            ) { id in
                settings.subtitleSize = id
            }
        case .subtitleColor:
            return PickerSpec(
                options: ["white", "yellow", "cyan", "green"].map { PickerOption(id: $0, title: subtitleColorLabel($0)) },
                selectedID: settings.subtitleColor
            ) { id in
                settings.subtitleColor = id
            }
        case .subtitleBackground:
            let current = String(settings.subtitleBackgroundOpacity)
            let base = [0, 128, 204].map { PickerOption(id: String($0), title: subtitleBackgroundLabel($0)) }
            return PickerSpec(
                options: withCustom(base, current: current, label: subtitleBackgroundLabel(settings.subtitleBackgroundOpacity)),
                selectedID: current
            ) { id in
                settings.subtitleBackgroundOpacity = Int(id) ?? 128
            }
        case .startScreen:
            return PickerSpec(
                options: ["home", "live", "favourites", "lastChannel"].map { PickerOption(id: $0, title: startScreenLabel($0)) },
                selectedID: settings.startScreen
            ) { id in
                settings.startScreen = id
            }
        case .topShelfStyle:
            return PickerSpec(
                options: [
                    PickerOption(id: "poster", title: topShelfStyleLabel("poster")),
                    PickerOption(id: "carousel", title: topShelfStyleLabel("carousel"))
                ],
                selectedID: settings.topShelfStyle == "poster" ? "poster" : "carousel"
            ) { id in
                settings.topShelfStyle = id
            }
        case .topShelfContent:
            return PickerSpec(
                options: [
                    PickerOption(id: "featured", title: topShelfContentLabel("featured")),
                    PickerOption(id: "personal", title: topShelfContentLabel("personal"))
                ],
                selectedID: settings.topShelfContent == "personal" ? "personal" : "featured"
            ) { id in
                settings.topShelfContent = id
            }
        case .appLanguage:
            return PickerSpec(
                options: AppLanguage.allCases.map { PickerOption(id: $0.rawValue, title: appLanguageLabel($0.rawValue)) },
                selectedID: (AppLanguage(rawValue: settings.appLanguage) ?? .system).rawValue
            ) { id in
                settings.appLanguage = id
            }
        case .movieRating:
            return PickerSpec(
                options: ["all", "PG-13", "PG"].map { PickerOption(id: $0, title: movieRatingLimitLabel($0)) },
                selectedID: settings.maxMovieRating
            ) { id in
                settings.maxMovieRating = id
            }
        case .tvGuide, .categories, .subtitleStyle, .discover, .topShelf, .parental:
            return nil
        }
    }

    private var focusedOptionID: String? {
        guard case .row(let id)? = focus, id.hasPrefix("opt.") else { return nil }
        return String(id.dropFirst(4))
    }

    private func pickerContent(_ page: Page, spec: PickerSpec) -> some View {
        VStack(spacing: 10) {
            if page == .subtitleSize || page == .subtitleColor || page == .subtitleBackground {
                let preview = focusedOptionID
                subtitlePreview(
                    size: page == .subtitleSize ? (preview ?? settings.subtitleSize) : settings.subtitleSize,
                    color: page == .subtitleColor ? (preview ?? settings.subtitleColor) : settings.subtitleColor,
                    background: page == .subtitleBackground
                        ? (preview.flatMap(Int.init) ?? settings.subtitleBackgroundOpacity)
                        : settings.subtitleBackgroundOpacity
                )
                .padding(.bottom, 6)
            }
            ForEach(spec.options) { option in
                optionRow(option, isSelected: option.id == spec.selectedID) {
                    if option.id != spec.selectedID {
                        spec.apply(option.id)
                    }
                    popPage()
                }
            }
        }
    }

    private func subtitlePreview(size: String, color: String, background: Int) -> some View {
        let fontSize: CGFloat = switch size {
        case "small": 28
        case "large": 46
        default: 36
        }
        let textColor: Color = switch color {
        case "yellow": Color(red: 1.0, green: 1.0, blue: 0.0)
        case "cyan": Color(red: 0.22, green: 0.74, blue: 0.97)
        case "green": Color(red: 0.29, green: 0.87, blue: 0.50)
        default: .white
        }
        return ZStack(alignment: .bottom) {
            LinearGradient(
                colors: [
                    Color(red: 0.12, green: 0.24, blue: 0.38),
                    Color(red: 0.32, green: 0.20, blue: 0.24),
                    Color(red: 0.06, green: 0.07, blue: 0.10)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "mountain.2.fill")
                .font(.system(size: 120, weight: .regular))
                .foregroundStyle(.white.opacity(0.10))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(t("This is how your subtitles will look."))
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundStyle(textColor)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.black.opacity(Double(max(0, min(background, 255))) / 255.0))
                )
                .shadow(color: .black.opacity(background == 0 ? 0.9 : 0), radius: 3, y: 1)
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 210)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
        .animation(.easeOut(duration: 0.15), value: size)
        .animation(.easeOut(duration: 0.15), value: color)
        .animation(.easeOut(duration: 0.15), value: background)
        .accessibilityHidden(true)
    }

    private var accentSwatchRow: some View {
        HStack(spacing: 16) {
            Text(t("Accent Theme"))
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 16)
            ForEach(Self.accentThemes, id: \.self) { raw in
                let color = (OzAccentTheme(rawValue: raw) ?? .cyan).accent
                let isSelected = settings.accentTheme == raw
                Button {
                    settings.accentTheme = raw
                    showFeedback("\(t("Accent Theme")): \(themeLabel(raw))")
                } label: {
                    ZStack {
                        Circle()
                            .fill(color)
                            .frame(width: 44, height: 44)
                        if isSelected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 21, weight: .heavy))
                                .foregroundStyle(.black.opacity(0.8))
                        }
                    }
                }
                .buttonStyle(OzButtonStyle(variant: isSelected ? .secondary : .subtle, cornerRadius: 34, horizontalPadding: 10, verticalPadding: 10, focusScale: 1.10))
                .focused($focus, equals: .row("accent.\(raw)"))
                .accessibilityLabel(themeLabel(raw))
                .accessibilityIdentifier("tv.settings.row.accent.\(raw)")
            }
        }
        .padding(.leading, 26)
        .padding(.trailing, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(0.06))
        )
        .focusSection()
    }

    // MARK: - Rows

    private func navRow(
        _ id: String,
        title: String,
        value: String? = nil,
        destructive: Bool = false,
        showsChevron: Bool = true,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 18) {
                Text(title)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(destructive && !disabled ? Self.destructiveColor : .white)
                    .lineLimit(1)
                Spacer(minLength: 16)
                if let value, !value.isEmpty {
                    Text(value)
                        .font(.system(size: 26, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.62))
                        .lineLimit(1)
                }
                if showsChevron {
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white.opacity(0.42))
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 16, horizontalPadding: 26, verticalPadding: 16, focusScale: 1.012))
        .disabled(disabled)
        .focused($focus, equals: .row(id))
        .accessibilityIdentifier("tv.settings.row.\(id)")
    }

    private func toggleRow(_ id: String, title: String, isOn: Bool, valueOverride: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 18) {
                Text(title)
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 16)
                Text(valueOverride ?? t(isOn ? "On" : "Off"))
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .foregroundStyle(isOn ? Color.black.opacity(0.85) : .white.opacity(0.70))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 5)
                    .background(
                        Capsule().fill(isOn ? theme.accent : Color.white.opacity(0.12))
                    )
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 16, horizontalPadding: 26, verticalPadding: 16, focusScale: 1.012))
        .focused($focus, equals: .row(id))
        .accessibilityIdentifier("tv.settings.row.\(id)")
        .accessibilityValue(valueOverride ?? t(isOn ? "On" : "Off"))
    }

    private func optionRow(_ option: PickerOption, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 18) {
                Image(systemName: "checkmark")
                    .font(.system(size: 25, weight: .bold))
                    .foregroundStyle(theme.accent)
                    .opacity(isSelected ? 1 : 0)
                    .frame(width: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(option.title)
                        .font(.system(size: 29, weight: isSelected ? .bold : .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let detail = option.detail {
                        Text(detail)
                            .font(.system(size: 21, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 16, horizontalPadding: 22, verticalPadding: 14, focusScale: 1.012))
        .focused($focus, equals: .row("opt.\(option.id)"))
        .accessibilityIdentifier("tv.settings.option.\(option.id)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - Confirmations

    private var confirmationTitle: String {
        switch pendingConfirmation {
        case .signOut?: return t("Sign Out of Provider?")
        case .clearHistory?: return t("Clear Watch History?")
        case .resetAll?: return t("Reset All Settings?")
        case nil: return ""
        }
    }

    private func confirmationButtonTitle(_ action: Confirmation) -> String {
        switch action {
        case .signOut: return t("Sign Out")
        case .clearHistory: return t("Clear")
        case .resetAll: return t("Reset")
        }
    }

    private func confirmationMessage(_ action: Confirmation) -> String {
        switch action {
        case .signOut:
            return tf("{1} will be disconnected from this Apple TV.", activeProviderName)
        case .clearHistory:
            return t("Clear recently watched titles and Top Shelf history.")
        case .resetAll:
            return t("Every setting returns to its default. Your providers, profiles and parental PIN are kept.")
        }
    }

    private func performConfirmed(_ action: Confirmation) {
        switch action {
        case .signOut:
            onSignOutProvider()
        case .clearHistory:
            onClearWatchHistory()
            showFeedback(t("Watch history cleared"))
            focusRow("manageProfiles")
        case .resetAll:
            var reset = AppSettings.default
            reset.parentalPIN = settings.parentalPIN
            reset.maxMovieRating = settings.maxMovieRating
            settings = reset
            showFeedback(t("All settings reset"))
        }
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
    let playerBox: OzVLCPlayerBox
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
        playerBox.player.drawable = view.videoView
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
        let activePlayer = playerBox.player
        if activePlayer.drawable as? UIView !== uiView.videoView {
            activePlayer.drawable = uiView.videoView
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
    @Environment(\.ozTheme) private var theme
    private enum Control: Hashable {
        case scrubber
        case previous, previousChapter, stepBack, playPause, goLive, stepForward, nextChapter, next
        case chapters, mediaInfo, queueToggle, download, favourite, lastChannel, aspectOptions, trackOptions, close
    }

    private enum PlayerOptionsSubPage: String, Hashable {
        case root, speed, sleep, quality, aspect, boost, fixPlayback, deinterlace, decoder

        /// Sub-page Menu/back target; the raw value of the page is the focus ID of the row that opened it.
        var parent: PlayerOptionsSubPage? {
            switch self {
            case .root: return nil
            case .deinterlace, .decoder: return .fixPlayback
            default: return .root
            }
        }
    }

    private enum TrackOptionsSubPage: String, Hashable {
        case root, audioSync, subtitleSync
    }

    private let accentRed = Color(red: 1.0, green: 0.04, blue: 0.04)

    @StateObject private var playerBox = OzVLCPlayerBox()
    private var player: VLCMediaPlayer { playerBox.player }
    @State private var activeSessionGeneration: UInt64 = 0
    @State private var liveStallWatchdog = LiveStreamStallWatchdog()
    @State private var isLivePlaybackArmed = false
    @State private var showingStallBufferingMessage = false
    @State private var showingOpeningMessage = false
    @State private var playbackMessage: String?
    @State private var isPaused = false
    @State private var hudHideTask: Task<Void, Never>?
    @State private var currentSeconds: Double = 0
    @State private var durationSeconds: Double = 0
    @State private var pendingResumeSeconds: Double = 0
    @State private var pendingSeekTarget: Double?
    @State private var seekInFlightTarget: Double?
    @State private var seekGraceUntil: ContinuousClock.Instant?
    @State private var seekCommitTask: Task<Void, Never>?
    @State private var seekRecoveryTask: Task<Void, Never>?
    @State private var siblingVariants: [StreamVariant] = []
    @State private var isPanScrubbing = false
    @State private var lastPanScrubTime: ContinuousClock.Instant?
    @State private var scrubOriginSeconds: Double?
    @State private var scrubStreak = 0
    @State private var scrubStreakDirection = 0
    @State private var lastDiscreteScrubTime: ContinuousClock.Instant?
    @State private var liveEdgeTracker = LiveEdgeTracker()
    @State private var showingTrackOptions = false
    @State private var showingChapterOptions = false
    @State private var audioTrackNames: [String] = []
    @State private var selectedAudioIndex: Int?
    @State private var subtitleTrackNames: [String] = []
    @State private var selectedSubtitleIndex: Int?
    @State private var startupTask: Task<Void, Never>?
    @State private var originScopeKey: String? = nil
    @State private var isApplyingResume = false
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
    @State private var playbackDoctor = PlaybackDoctorTiming()
    @State private var firstPictureProbe: Task<Void, Never>?
    @State private var activeAudioBoostPercent: Int = 100
    @State private var activeDeinterlaceMode: String = "auto"
    @State private var forceSoftwareDecoder: Bool = false
    @State private var reconnectAttempt = 0
    @State private var reconnectTimer = StreamReconnectTimer()
    @State private var reconnectFailed = false
    @State private var forceFullQuality = false
    @State private var activeVariantOverrideURL: URL?
    @State private var activeVariantItemID: String?
    @State private var activeVariantLabel: String?
    @State private var failedVariantIDs: Set<String> = []
    @State private var localDownloadedURL: URL?
    @State private var sleepRemainingSeconds: Int?
    @State private var sleepSelectedMinutes = 0
    @State private var sleepAtEndOfPlayback = false
    @State private var optionsSubPage: PlayerOptionsSubPage = .root
    @State private var trackSubPage: TrackOptionsSubPage = .root
    @FocusState private var focusedControl: Control?
    @FocusState private var focusedInspectorRow: String?
    @FocusState private var focusedDrawerChannelID: String?
    @FocusState private var focusedInfoClose: Bool
    @FocusState private var focusedRetryButton: Bool

    let url: URL
    let liveArtworkURL: URL?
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
    @Binding var showingAspectOptions: Bool
    @Binding var showExternalSubtitlesSheet: Bool
    let appSettings: AppSettings
    let drawerTitle: String
    let drawerIcon: String
    let drawerItems: [StreamItem]
    let currentDrawerItemID: String?
    let onSelectDrawerItem: ((StreamItem) -> Void)?
    let loadMediaInfo: (() async -> MediaInfoDetails)?
    let nextEpisodeTitle: String?
    let onToggleFavourite: () -> Void
    let onPlaybackStarted: () -> Void
    let onRecallLastChannel: (() -> Void)?
    let onProgressUpdate: (Double, Double, Bool, String) -> Void
    let onBack: () -> Void
    var currentProviderScopeKey: String = ""
    var loadSiblingVariants: (() async -> [StreamVariant])? = nil
    var resolveVariantURL: ((StreamItem) -> URL?)? = nil
    var lanSync: NearbyProviderSync? = nil
    var onRemoteQueueNext: (() -> Bool)? = nil
    var isConciergePlayback: Bool = false
    var activeConciergeVibe: ConciergeVibe = .surprise
    var conciergeReason: String = ""
    var onPickConciergeVibe: ((ConciergeVibe) -> Void)? = nil
    /// Remembered (audio, subtitle) language codes; nil leaves that preference unchanged.
    var onUpdatePreferredTrackLanguages: ((String?, String?) -> Void)? = nil
    let onPrevious: (() -> Void)?
    let onNext: (() -> Void)?

    private var isBehindLive: Bool {
        !allowsSeeking && liveEdgeTracker.isBehindLive(isPaused: isPaused)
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

    private func makeConfiguredMedia(forceFreshLive: Bool = false, startSeconds: Double = 0) -> VLCMedia? {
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
        if allowsSeeking && activeURL.pathExtension.lowercased() == "mkv" {
            // VLC 4.0's native MKV demuxer opens extra HTTP Range connections without loading Cues and stalls on Xtream tokens;
            // keep native VLC demuxing for MP4/MOV/TS so HTTP Range seeking stays fast and reliable.
            media.addOption(":demux=avformat")
        }
        if allowsSeeking && activeURL.isFileURL && startSeconds >= 10 {
            // Only use `:start-time` for local files; on remote HTTP IPTV VOD it issues an early Range seek during Open()
            // that can stall single-connection Xtream panels and trigger reconnect loops.
            media.addOption(":start-time=\(Int(startSeconds))")
        }
        if !allowsSeeking {
            let caching = LiveCachingPolicy.effectiveCachingMs(
                configuredMs: appSettings.liveCachingMs,
                isLowData: isUsingLowData
            )
            media.addOption(":network-caching=\(caching)")
            media.addOption(":live-caching=\(caching)")
        } else if isUsingLowData {
            media.addOption(":network-caching=800")
            media.addOption(":file-caching=600")
        } else {
            media.addOption(":network-caching=1500")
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
        // VLC keeps its rate across media on the reused player, so always re-assert the session speed (1× included).
        let targetRate = allowsSeeking ? activePlaybackSpeed : 1.0
        if abs(Double(player.rate) - targetRate) > 0.01 {
            player.rate = Float(targetRate)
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
        firstPictureProbe?.cancel()
        seekCommitTask?.cancel()
        seekRecoveryTask?.cancel()
        reconnectTimer.cancel()
        if !silentReconnect {
            reconnectAttempt = 0
            reconnectFailed = false
        }
        pendingSeekTarget = nil
        seekInFlightTarget = nil
        seekGraceUntil = nil
        scrubOriginSeconds = nil
        isPanScrubbing = false
        scrubStreak = 0
        scrubStreakDirection = 0
        isPaused = false
        currentSeconds = max(0, startSeconds)
        if !silentReconnect {
            durationSeconds = 0
        }
        if !allowsSeeking {
            liveEdgeTracker.reset()
            liveStallWatchdog.reset()
            isLivePlaybackArmed = false
            showingStallBufferingMessage = false
        }
        let sessionGen = playerBox.beginNewSession()
        activeSessionGeneration = sessionGen
        pendingResumeSeconds = allowsSeeking && startSeconds >= 10 ? startSeconds : 0
        isApplyingResume = pendingResumeSeconds >= 10
        currentSeconds = pendingResumeSeconds
        if silentReconnect {
            showingOpeningMessage = false
            playbackMessage = nil
        } else if forceFreshLive {
            showingOpeningMessage = true
            playbackMessage = L10n.t("Resetting to live stream…", language: lang)
            revealControls(preferPlayPause: focusedControl == nil)
        } else if isApplyingResume {
            showingOpeningMessage = true
            playbackMessage = L10n.format("Resuming at {1}…", Self.formatClock(pendingResumeSeconds), language: lang)
            revealControls(preferPlayPause: focusedControl == nil)
        } else {
            showingOpeningMessage = true
            playbackMessage = L10n.format("Opening {1}…", title, language: lang)
            revealControls(preferPlayPause: focusedControl == nil)
        }
        player.stop()
        didSyncVideoGeometry = false
        lastObservedVideoSize = .zero
        if let view = drawableContainer, player.drawable as? UIView !== view {
            player.drawable = view
        }
        player.audio?.isMuted = isApplyingResume

        startupTask = Task {
            if !allowsSeeking {
                await OzVLCPlayerConfig.awaitPendingRetirements()
                guard !Task.isCancelled, !isPaused, activeSessionGeneration == sessionGen else { return }
            }
            // Wait up to ~120ms if SwiftUI hasn't laid out the full-screen drawable bounds yet so VLCKit's vout never initializes at 0x0
            for _ in 0..<6 {
                if let view = drawableContainer, view.bounds.width > 10 && view.bounds.height > 10 {
                    break
                }
                try? await Task.sleep(for: .milliseconds(20))
                guard !Task.isCancelled, activeSessionGeneration == sessionGen else { return }
            }
            if let view = drawableContainer, player.drawable as? UIView !== view {
                player.drawable = view
            }
            guard !Task.isCancelled, !isPaused, activeSessionGeneration == sessionGen else { return }
            player.media = makeConfiguredMedia(forceFreshLive: forceFreshLive, startSeconds: pendingResumeSeconds)
            playerBox.markPlaybackStarted()
            player.play()
            if !allowsSeeking {
                liveStallWatchdog.reset()
                isLivePlaybackArmed = true
            }
            startFirstPictureProbe()
            var runtimeSettings = appSettings
            runtimeSettings.deinterlaceMode = activeDeinterlaceMode
            runtimeSettings.audioBoostPercent = activeAudioBoostPercent
            OzVLCPlayerConfig.applyRuntimeSettings(to: player, settings: runtimeSettings, isLive: !allowsSeeking)
            if !silentReconnect {
                if originScopeKey == nil {
                    originScopeKey = currentProviderScopeKey
                }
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

            // Live streams use the single unified telemetry + LiveStreamStallWatchdog path for startup timeout and stall recovery.
            if !allowsSeeking {
                return
            }

            var retriedStopped = false
            let deadline = ContinuousClock.now + .seconds(25)
            while ContinuousClock.now < deadline {
                guard !Task.isCancelled, activeSessionGeneration == sessionGen else { return }
                if isPaused {
                    player.audio?.isMuted = false
                    isApplyingResume = false
                    playbackMessage = nil
                    return
                }
                if player.isPlaying {
                    recordFirstPicture()
                    if player.hasVideoOut {
                        syncVideoGeometry()
                        didSyncVideoGeometry = true
                        lastObservedVideoSize = player.videoSize
                    }
                    await applyPendingResumeIfNeeded()
                    if player.hasVideoOut && (!didSyncVideoGeometry || player.videoSize != lastObservedVideoSize) {
                        syncVideoGeometry()
                        didSyncVideoGeometry = true
                        lastObservedVideoSize = player.videoSize
                    }
                    if !Task.isCancelled {
                        playbackMessage = nil
                    }
                    return
                }
                if player.state == .stopped && !retriedStopped {
                    retriedStopped = true
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled, !isPaused, activeSessionGeneration == sessionGen else { return }
                    playbackDoctor.recordReconnect()
                    player.media = makeConfiguredMedia(forceFreshLive: forceFreshLive, startSeconds: pendingResumeSeconds)
                    player.play()
                } else if player.state == .error {
                    player.audio?.isMuted = false
                    isApplyingResume = false
                    scheduleAutoReconnect(generation: sessionGen)
                    return
                }
                try? await Task.sleep(for: .milliseconds(200))
            }
            guard !Task.isCancelled, !isPaused, activeSessionGeneration == sessionGen else { return }
            player.audio?.isMuted = false
            isApplyingResume = false
            if player.isPlaying {
                playbackMessage = nil
            } else {
                scheduleAutoReconnect(generation: sessionGen)
            }
        }
    }

    private func scheduleAutoReconnect(generation: UInt64? = nil, force: Bool = false) {
        let expectedGen = generation ?? activeSessionGeneration
        guard !isPaused, !reconnectTimer.isPending, activeSessionGeneration == expectedGen else { return }
        showingStallBufferingMessage = false
        showingOpeningMessage = false
        if reconnectAttempt < StreamReconnectPolicy.maxAttempts {
            reconnectAttempt += 1
            let attempt = reconnectAttempt
            reconnectFailed = false
            playbackMessage = L10n.format("Reconnecting ({1}/{2})…", "\(attempt)", "\(StreamReconnectPolicy.maxAttempts)", language: lang)
            let delay = StreamReconnectPolicy.delaySeconds(forAttempt: attempt)
            reconnectTimer.schedule(after: .seconds(delay)) {
                guard !isPaused, activeSessionGeneration == expectedGen else { return }
                if !force, player.isPlaying { return }
                playbackDoctor.recordReconnect()
                let resumeAnchor = seekInFlightTarget ?? pendingSeekTarget ?? currentSeconds
                startPlayback(
                    startSeconds: allowsSeeking ? resumeAnchor : 0,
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
                let resumeAnchor = seekInFlightTarget ?? pendingSeekTarget ?? currentSeconds
                startPlayback(
                    startSeconds: allowsSeeking ? resumeAnchor : 0,
                    forceFreshLive: !allowsSeeking,
                    silentReconnect: false
                )
                return
            }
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
            subtitle: playbackSection.rawValue,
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
            if allowsSeeking {
                samplePlaybackMetrics(forceReport: true)
            }
            if onRemoteQueueNext?() != true {
                onNext?()
            }
        case .zapPrevious:
            if allowsSeeking {
                samplePlaybackMetrics(forceReport: true)
            }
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
        liveEdgeTracker.reset()
        didApplyPreferredTracks = false
        startPlayback(startSeconds: 0, forceFreshLive: true)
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

    private func applyPendingResumeIfNeeded() async {
        guard allowsSeeking, pendingResumeSeconds >= 10 else {
            player.audio?.isMuted = false
            isApplyingResume = false
            return
        }
        let targetSeconds = pendingResumeSeconds
        pendingResumeSeconds = 0

        for _ in 0..<20 {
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

        // If local `:start-time` already positioned playback at/near the resume point, unmute immediately without an extra seek.
        let initialLiveSec = Double(player.time.value?.intValue ?? -1) / 1000.0
        if player.isPlaying && initialLiveSec + 8 >= effectiveTarget {
            currentSeconds = initialLiveSec
            player.audio?.isMuted = false
            isApplyingResume = false
            return
        }

        seekInFlightTarget = effectiveTarget
        seekGraceUntil = .now + .seconds(7)
        if player.isSeekable {
            player.time = VLCTime(int: Int32(effectiveTarget * 1000))
        } else if durationSeconds > 0 {
            player.position = min(max(effectiveTarget / durationSeconds, 0), 0.995)
        }

        var landedMs: Int?
        for _ in 0..<14 {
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
                        seekInFlightTarget = nil
                        seekGraceUntil = nil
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

    private func startFirstPictureProbe() {
        guard playbackDoctor.firstPictureMilliseconds == nil else { return }
        firstPictureProbe = Task {
            let deadline = ContinuousClock.now + .seconds(30)
            while !Task.isCancelled, playbackDoctor.firstPictureMilliseconds == nil, ContinuousClock.now < deadline {
                recordFirstPicture()
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
    }

    private func recordFirstPicture() {
        guard playbackDoctor.firstPictureMilliseconds == nil,
              player.state == .playing,
              let media = player.media else { return }
        playbackDoctor.recordPicture(displayedCount: media.statistics.displayedPictures, uptime: ProcessInfo.processInfo.systemUptime)
    }

    private func samplePlaybackMetrics(forceReport: Bool = false, persistProgress: Bool = true) {
        recordFirstPicture()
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

        let now = ContinuousClock.now
        let inSeekGrace = seekGraceUntil.map { now < $0 } ?? false
        if pendingSeekTarget == nil {
            if inSeekGrace, let target = seekInFlightTarget {
                let liveSec = Double(elapsedMs) / 1000.0
                if player.isPlaying && elapsedMs > 0 && abs(liveSec - target) <= 15 {
                    currentSeconds = liveSec
                    seekInFlightTarget = nil
                    seekGraceUntil = nil
                } else {
                    currentSeconds = target
                }
            } else if elapsedMs > 0 {
                seekInFlightTarget = nil
                seekGraceUntil = nil
                currentSeconds = Double(elapsedMs) / 1000.0
            }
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
            onProgressUpdate(currentSeconds, durationSeconds, forceReport, originScopeKey ?? currentProviderScopeKey)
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
            if reconnectTimer.isPending {
                reconnectTimer.cancel()
                reconnectAttempt = 0
            }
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
        let magnitude = scrubStreak == 1
            ? Double(max(appSettings.skipStepSeconds, 10))
            : ScrubCalculator.discreteStep(durationSeconds: durationSeconds, streak: scrubStreak)
        scrubPreview(by: Double(direction) * magnitude, commitDelayMs: 360)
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
            scrubOriginSeconds = pendingSeekTarget ?? seekInFlightTarget ?? currentSeconds
        }
        let base = pendingSeekTarget ?? seekInFlightTarget ?? currentSeconds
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
        seekInFlightTarget = target
        seekGraceUntil = .now + .seconds(7)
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
            var stuckPlayingTicks = 0
            var lastObservedMs: Int?
            // Give IPTV HTTP Range seek up to ~7.5s to buffer; never tear down playback while actively buffering or opening.
            for _ in 0..<15 {
                try? await Task.sleep(for: .milliseconds(500))
                guard !Task.isCancelled, !isPaused, pendingSeekTarget == nil else { return }

                switch player.state {
                case .paused:
                    player.play()
                case .opening:
                    stuckPlayingTicks = 0
                    lastObservedMs = nil
                case .stopped, .error, .nothingSpecial:
                    startPlayback(startSeconds: target, silentReconnect: true)
                    return
                case .playing:
                    let nowMs = player.time.value?.intValue ?? 0
                    let liveSec = Double(nowMs) / 1000.0
                    if let prev = lastObservedMs, nowMs > prev, abs(liveSec - target) <= 20 {
                        seekInFlightTarget = nil
                        seekGraceUntil = nil
                        return
                    }
                    if lastObservedMs == nowMs {
                        stuckPlayingTicks += 1
                    } else {
                        stuckPlayingTicks = 0
                        lastObservedMs = nowMs
                    }
                    if stuckPlayingTicks >= 8 {
                        startPlayback(startSeconds: target, silentReconnect: true)
                        return
                    }
                default:
                    stuckPlayingTicks = 0
                    lastObservedMs = nil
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
        let size: CGFloat = prominent ? 74 : 60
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
                .font(.system(size: prominent ? 32 : 26, weight: .bold))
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
                .font(.system(size: 26, weight: .heavy, design: .rounded))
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
                    .font(.system(size: 25, weight: .bold))
                Text(label)
                    .font(.system(size: 25, weight: .bold, design: .rounded))
            }
            .environment(\.layoutDirection, lang.isRTL ? .rightToLeft : .leftToRight)
            .foregroundStyle(isFocused ? .black : (infoOverlayVisible ? .cyan : .white))
            .padding(.horizontal, 22)
            .frame(height: 60)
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
                    .font(.system(size: 24, weight: .bold))
                Text(drawerTitle)
                    .font(.system(size: 25, weight: .bold, design: .rounded))
            }
            .environment(\.layoutDirection, lang.isRTL ? .rightToLeft : .leftToRight)
            .foregroundStyle(isFocused ? .black : (isOpen ? .cyan : .white))
            .padding(.horizontal, 22)
            .frame(height: 60)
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
        let behind = isBehindLive

        return Button {
            revealControls()
            resetToLiveStream()
        } label: {
            HStack(spacing: 9) {
                Circle()
                    .fill(behind ? Color.orange : accentRed)
                    .frame(width: 10, height: 10)
                Text(L10n.t(behind ? "Go Live" : "Reset Live", language: lang))
                    .font(.system(size: 25, weight: .bold, design: .rounded))
                    .foregroundStyle(isFocused ? .black : .white)
            }
            .padding(.horizontal, 20)
            .frame(height: 60)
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

    private var anyInspectorOverlayVisible: Bool {
        infoOverlayVisible || showingAspectOptions || showingTrackOptions || showExternalSubtitlesSheet
    }

    private var mediaInfoOverlay: some View {
        let info = mediaInfo
        let metaBits: [String] = [
            info?.releaseYear,
            info?.rating.map { "★ \($0)" },
            info?.duration
        ].compactMap { $0 }
        return OzTVModalShell(
            style: .inspector(width: 700),
            title: info?.title ?? title,
            subtitle: metaBits.isEmpty ? info?.genre : metaBits.joined(separator: "  ·  "),
            onClose: { infoOverlayVisible = false }
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top, spacing: 18) {
                        AsyncImage(url: info?.artwork) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(.white.opacity(0.08))
                                .overlay(
                                    Image(systemName: isSeriesPlayback ? "tv" : "film")
                                        .font(.system(size: 42))
                                        .foregroundStyle(.white.opacity(0.45))
                                )
                        }
                        .frame(width: 126, height: 184)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                        VStack(alignment: .leading, spacing: 10) {
                            if let genre = info?.genre, !genre.isEmpty {
                                Text(genre)
                                    .font(.system(size: 21, weight: .semibold, design: .rounded))
                                    .foregroundStyle(theme.accent)
                                    .lineLimit(2)
                            }
                            if let director = info?.director, !director.isEmpty {
                                Text(L10n.format("Director: {1}", director, language: lang))
                                    .font(.system(size: 21, weight: .medium, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.76))
                                    .lineLimit(2)
                            }
                            if let imdbID = info?.imdbID {
                                Text("IMDb: \(imdbID)")
                                    .font(.system(size: 18, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.yellow.opacity(0.92))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(.yellow.opacity(0.14), in: Capsule())
                            }
                        }
                    }

                    if isLoadingMediaInfo {
                        HStack(spacing: 12) {
                            ProgressView().tint(theme.accent)
                            Text(L10n.t("Loading details from provider & IMDb…", language: lang))
                                .font(.system(size: 22, weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.78))
                        }
                        .padding(.vertical, 8)
                    } else {
                        if let plot = info?.plot {
                            Text(plot)
                                .font(.system(size: 23, weight: .regular, design: .rounded))
                                .foregroundStyle(.white.opacity(0.88))
                                .lineSpacing(4)
                        } else {
                            Text(L10n.t("No synopsis available for this title.", language: lang))
                                .font(.system(size: 22, weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.60))
                        }

                        if let cast = info?.cast {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(L10n.t("Cast", language: lang).uppercased())
                                    .font(.system(size: 17, weight: .heavy, design: .rounded))
                                    .tracking(1.1)
                                    .foregroundStyle(theme.accent)
                                Text(cast)
                                    .font(.system(size: 21, weight: .medium, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.80))
                            }
                        }

                        if let sources = info?.sources, !sources.isEmpty {
                            Text(L10n.format("Source: {1}", sources.joined(separator: " · "), language: lang))
                                .font(.system(size: 18, weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.48))
                                .padding(.top, 4)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            .focusable(true)
            .focused($focusedInfoClose)
        }
    }

    var body: some View {
        ZStack {
            VLCPlayerSurface(
                playerBox: playerBox,
                isIdleFocusable: !controlsVisible && !channelDrawerVisible && !anyInspectorOverlayVisible,
                onWake: { revealControls(preferPlayPause: true) },
                onPlayPause: { togglePlayPause() },
                onQuickLeft: {
                    if allowsSeeking {
                        step(by: -Double(appSettings.skipStepSeconds))
                    } else if let onPrevious {
                        onPrevious()
                    } else {
                        revealControls(preferPlayPause: true)
                    }
                },
                onQuickRight: {
                    if allowsSeeking {
                        step(by: Double(appSettings.skipStepSeconds))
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

            if controlsVisible && !anyInspectorOverlayVisible {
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
                        HStack(alignment: .top, spacing: 24) {
                            if let liveArtworkURL {
                                OzResilientImage(urls: [liveArtworkURL], contentMode: .fit) {
                                    Image(systemName: "dot.radiowaves.left.and.right")
                                        .font(.system(size: 28))
                                }
                                .frame(width: 76, height: 58)
                                .accessibilityHidden(true)
                            }
                            VStack(alignment: .leading, spacing: 8) {
                                Text(title)
                                    .font(.system(size: 44, weight: .bold, design: .rounded))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .shadow(color: .black.opacity(0.6), radius: 6, y: 2)

                                if playbackSection == .live {
                                    Text(L10n.t("LIVE", language: lang))
                                        .font(.system(size: 22, weight: .heavy, design: .rounded))
                                        .foregroundStyle(.white)
                                }
                            }

                            Spacer(minLength: 20)

                            HStack(spacing: 12) {
                                if effectivePlaybackURL.isFileURL {
                                    Label(L10n.t("Offline", language: lang), systemImage: "checkmark.circle.fill")
                                        .font(.system(size: 23, weight: .bold, design: .rounded))
                                        .foregroundStyle(.green)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 6)
                                        .background(.green.opacity(0.18), in: Capsule())
                                } else if let activeDL = downloadManager.activeJob(section: playbackSection, itemID: playableItemID) {
                                    let dlText = activeDL.state == .paused
                                        ? "\(L10n.t("Paused", language: lang)) · \(Int(activeDL.progress * 100))%"
                                        : "\(L10n.t("Downloading", language: lang)) \(Int(activeDL.progress * 100))%"
                                    Label(dlText, systemImage: "arrow.down.circle.fill")
                                        .font(.system(size: 23, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(activeDL.state == .paused ? .orange : .cyan)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 6)
                                        .background((activeDL.state == .paused ? Color.orange : Color.cyan).opacity(0.18), in: Capsule())
                                }

                                if isUsingLowData {
                                    if let quality = lowDataQualityLabel {
                                        Label(L10n.format("Low Data · Playing {1}", quality, language: lang), systemImage: "leaf.fill")
                                            .font(.system(size: 23, weight: .bold, design: .rounded))
                                            .foregroundStyle(.green)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 6)
                                            .background(.green.opacity(0.18), in: Capsule())
                                    } else if isHighBandwidthSource {
                                        Label(L10n.t("Low Data · 4K Stream", language: lang), systemImage: "exclamationmark.triangle.fill")
                                            .font(.system(size: 23, weight: .bold, design: .rounded))
                                            .foregroundStyle(.orange)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 6)
                                            .background(.orange.opacity(0.18), in: Capsule())
                                    }
                                }

                                if activeAudioDelayMs != 0 {
                                    Text("\(activeAudioDelayMs > 0 ? "+" : "")\(activeAudioDelayMs) ms")
                                        .font(.system(size: 23, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 13)
                                        .padding(.vertical, 6)
                                        .background(.white.opacity(0.16), in: Capsule())
                                }

                                if let sleepRemainingSeconds, sleepRemainingSeconds > 0 {
                                    let mins = max(1, (sleepRemainingSeconds + 59) / 60)
                                    Label(L10n.format("Sleep in {1}m", "\(mins)", language: lang), systemImage: "moon.zzz.fill")
                                        .font(.system(size: 24, weight: .bold, design: .rounded))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 6)
                                        .background(.white.opacity(0.16), in: Capsule())
                                } else if sleepAtEndOfPlayback && allowsSeeking {
                                    Label(L10n.t("Sleep after episode", language: lang), systemImage: "moon.zzz.fill")
                                        .font(.system(size: 24, weight: .bold, design: .rounded))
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

                        // Bottom YouTube TV stack: Timecode -> Edge-to-Edge Red Scrubber -> Circular Controls
                        let isScrubbingActive = allowsSeeking && durationSeconds > 0 && (focusedControl == .scrubber || pendingSeekTarget != nil)
                        VStack(alignment: .leading, spacing: 18) {
                            HStack(alignment: .center, spacing: 16) {
                                if allowsSeeking && durationSeconds > 0 {
                                    HStack(spacing: 8) {
                                        Text(Self.formatClock(currentSeconds))
                                            .font(.system(size: 32, weight: .bold, design: .rounded))
                                            .monospacedDigit()
                                            .foregroundStyle(.white)
                                        Text("/")
                                            .font(.system(size: 30, weight: .semibold, design: .rounded))
                                            .foregroundStyle(.white.opacity(0.45))
                                        Text(Self.formatClock(durationSeconds))
                                            .font(.system(size: 31, weight: .semibold, design: .rounded))
                                            .monospacedDigit()
                                            .foregroundStyle(.white.opacity(0.72))
                                        if let chapterTitle = currentChapter?.name.trimmingCharacters(in: .whitespacesAndNewlines), !chapterTitle.isEmpty {
                                            Text("·  \(chapterTitle)")
                                                .font(.system(size: 28, weight: .semibold, design: .rounded))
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
                                    .font(.system(size: 26, weight: .medium, design: .rounded))
                                    .foregroundStyle(isBehindLive ? .orange : .white.opacity(0.74))
                                }

                                Spacer()

                                if allowsSeeking && durationSeconds > currentSeconds {
                                    HStack(spacing: 12) {
                                        if let endsAt = OzMatchAndClockEngine.endsAtClockString(remainingSeconds: durationSeconds - currentSeconds) {
                                            Label("\(L10n.t("Ends", language: lang)) \(endsAt)", systemImage: "clock")
                                                .font(.system(size: 24, weight: .semibold, design: .rounded))
                                                .foregroundStyle(.white.opacity(0.76))
                                        }
                                        Text("-\(Self.formatClock(durationSeconds - currentSeconds))")
                                            .font(.system(size: 28, weight: .semibold, design: .rounded))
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
                                            samplePlaybackMetrics(forceReport: true)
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
                                            samplePlaybackMetrics(forceReport: true)
                                            onNext?()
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

                                        if isBehindLive {
                                            liveResetButton
                                        }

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
                            bottomQueueShelf { chosen in
                                if allowsSeeking {
                                    samplePlaybackMetrics(forceReport: true)
                                }
                                onSelectDrawerItem(chosen)
                            }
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
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            if showingAspectOptions {
                tvPlayerOptionsSheet
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            if showingTrackOptions {
                tvTrackOptionsSheet
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            if showExternalSubtitlesSheet {
                ExternalSubtitleSheet(
                    initialQuery: title,
                    imdbID: mediaInfo?.imdbID,
                    onClose: { showExternalSubtitlesSheet = false }
                ) { localURL, _ in
                    _ = player.addPlaybackSlave(localURL, type: .subtitle, enforce: true)
                }
                .environment(\.ozTheme, theme)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }

            if let playbackMessage {
                VStack(spacing: 18) {
                    Text(playbackMessage)
                        .font(.system(size: 34, weight: .semibold))
                        .multilineTextAlignment(.center)
                    if reconnectFailed {
                        Button {
                            startPlayback(
                                startSeconds: allowsSeeking ? currentSeconds : 0,
                                forceFreshLive: !allowsSeeking
                            )
                        } label: {
                            Label(L10n.t("Retry", language: lang), systemImage: "arrow.clockwise")
                                .font(.system(size: 30, weight: .bold, design: .rounded))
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
                StreamDiagnosticsOverlay(playerBox: playerBox, hardwareDecoding: !forceSoftwareDecoder, playbackDoctor: playbackDoctor)
                    .padding(.top, 52)
                    .padding(.leading, 56)
            }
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
            playbackDoctor = PlaybackDoctorTiming(startedAt: ProcessInfo.processInfo.systemUptime)
            mediaInfo = nil
            infoOverlayVisible = false
            didApplyPreferredTracks = false
            // Session-only player controls always start from built-in defaults so retired Settings fields never stick.
            activeAspectRatio = "default"
            activeAudioDelayMs = 0
            activeSubtitleDelayMs = 0
            activePlaybackSpeed = 1.0
            showDiagnosticsHUD = false
            activeAudioBoostPercent = 100
            activeDeinterlaceMode = "auto"
            forceSoftwareDecoder = false
            forceFullQuality = false
            optionsSubPage = .root
            trackSubPage = .root
            showingTrackOptions = false
            activeVariantOverrideURL = nil
            activeVariantItemID = playableItemID
            activeVariantLabel = siblingVariants.first(where: { $0.item.id == playableItemID })?.qualityLabel
            failedVariantIDs = []
            localDownloadedURL = url.isFileURL ? url : downloadManager.localMediaURL(section: playbackSection, itemID: playableItemID)
            // The minutes sleep timer is user-picked wall-clock state (initially nil) and intentionally survives
            // episode/channel changes; only the end-of-playback variant is tied to the current item.
            sleepAtEndOfPlayback = false
            detectedChapters = []
            chapterCheckAttempts = 0
            startPlayback(startSeconds: initialPositionSeconds)
            publishCompanionNowPlaying()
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
        .onChange(of: isBehindLive) { _, behind in
            if !behind && focusedControl == .goLive { focusedControl = .playPause }
        }
        .task(id: infoOverlayVisible) {
            guard infoOverlayVisible, mediaInfo == nil, let loadMediaInfo else { return }
            isLoadingMediaInfo = true
            mediaInfo = await loadMediaInfo()
            isLoadingMediaInfo = false
        }
        .task(id: "\(streamIdentity)-variants") {
            guard let loadSiblingVariants else { return }
            let resolved = await loadSiblingVariants()
            if !Task.isCancelled {
                siblingVariants = resolved
            }
        }
        // Include nextEpisodeTitle so async queue loads (e.g. Continue Watching) refresh captured nextEpisodeTitle/onNext closures
        .task(id: "\(streamIdentity)-telemetry-\(nextEpisodeTitle ?? "")") {
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                tick += 1
                samplePlaybackMetrics(persistProgress: tick % 30 == 0)
                let inSeekGrace = seekGraceUntil.map { ContinuousClock.now < $0 } ?? false
                if !allowsSeeking {
                    if isLivePlaybackArmed && !reconnectFailed {
                        let stats = OzVLCPlayerConfig.liveStatsSample(from: player)
                        let status = liveStallWatchdog.recordSample(
                            uptimeSeconds: ProcessInfo.processInfo.systemUptime,
                            isUserPaused: isPaused,
                            isBuffering: playerBox.isBuffering,
                            stats: stats
                        )
                        switch status {
                        case .healthy:
                            if showingStallBufferingMessage || showingOpeningMessage {
                                showingStallBufferingMessage = false
                                showingOpeningMessage = false
                                playbackMessage = nil
                            }
                            if liveStallWatchdog.hasConfirmedRecovery && (reconnectAttempt > 0 || reconnectFailed || reconnectTimer.isPending) {
                                reconnectTimer.cancel()
                                reconnectAttempt = 0
                                reconnectFailed = false
                                showingStallBufferingMessage = false
                                showingOpeningMessage = false
                                playbackMessage = nil
                            }
                        case .buffering(let elapsed):
                            if elapsed >= 3.0 && playbackMessage == nil && !reconnectTimer.isPending {
                                showingStallBufferingMessage = true
                                playbackMessage = L10n.t("Buffering…", language: lang)
                            }
                        case .stalled:
                            if !isPaused && !reconnectTimer.isPending {
                                scheduleAutoReconnect(generation: activeSessionGeneration, force: true)
                            }
                        case .starting, .paused:
                            break
                        }
                        if !isPaused && !reconnectTimer.isPending {
                            let state = player.state
                            if state == .error || (state == .stopped && tick > 3) {
                                scheduleAutoReconnect(generation: activeSessionGeneration, force: true)
                            }
                        }
                    }
                } else if player.isPlaying {
                    if reconnectAttempt > 0 || reconnectFailed {
                        reconnectTimer.cancel()
                        reconnectAttempt = 0
                        reconnectFailed = false
                        playbackMessage = nil
                    }
                } else if !isPaused, !isApplyingResume, pendingSeekTarget == nil, !inSeekGrace, !reconnectFailed {
                    let isNaturalVODEnd = durationSeconds > 0 && currentSeconds + 20 >= durationSeconds
                    if player.state == .error || (player.state == .stopped && !isNaturalVODEnd && tick > 3) {
                        scheduleAutoReconnect(generation: activeSessionGeneration)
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
                if allowsSeeking && detectedChapters.isEmpty && chapterCheckAttempts < 5 && player.isPlaying {
                    refreshChaptersIfNeeded()
                }
                if allowsSeeking, !isPaused, !isApplyingResume, pendingSeekTarget == nil {
                    let isEnded = player.state == .stopping || (player.state == .stopped && durationSeconds > 0 && currentSeconds + 20 >= durationSeconds)
                    if isEnded {
                        let isNaturalEnd = durationSeconds > 0 && currentSeconds + 20 >= durationSeconds
                        if sleepAtEndOfPlayback && isNaturalEnd {
                            sleepAtEndOfPlayback = false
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
        .onChange(of: showingAspectOptions) { _, isOpen in
            if isOpen {
                hudHideTask?.cancel()
                optionsSubPage = .root
                focusInspectorRow(firstPlayerOptionsRowID)
            } else if controlsVisible && !anyInspectorOverlayVisible {
                resetHUDAutoHideTimer()
                focusedControl = .aspectOptions
            }
        }
        .onChange(of: showExternalSubtitlesSheet) { _, isOpen in
            if isOpen {
                hudHideTask?.cancel()
            } else if controlsVisible && !anyInspectorOverlayVisible {
                resetHUDAutoHideTimer()
                focusedControl = .trackOptions
            }
        }
        .onChange(of: showingTrackOptions) { _, isOpen in
            if isOpen {
                hudHideTask?.cancel()
                trackSubPage = .root
                focusInspectorRow(firstTrackOptionsRowID)
            } else if controlsVisible && !anyInspectorOverlayVisible {
                resetHUDAutoHideTimer()
                focusedControl = .trackOptions
            }
        }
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
            showingAspectOptions = false
            showingTrackOptions = false
            showExternalSubtitlesSheet = false
            player.audio?.isMuted = false
            if !isApplyingResume {
                samplePlaybackMetrics(forceReport: true)
            }
            isApplyingResume = false
            startupTask?.cancel()
            firstPictureProbe?.cancel()
            seekCommitTask?.cancel()
            seekRecoveryTask?.cancel()
            reconnectTimer.cancel()
            isLivePlaybackArmed = false
            playerBox.retireAndReset()
            lanSync?.publishedNowPlaying = nil
        }
    }

    // MARK: - Player Inspectors (Gear + CC)

    private struct InspectorOption: Identifiable {
        let id: String
        let title: String
        var subtitle: String? = nil
    }

    private static let speedOptions: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
    private static let sleepMinuteOptions: [Int] = [0, 15, 30, 45, 60, 90]
    private static let boostOptions: [Int] = [100, 125, 150, 175, 200]

    private func focusInspectorRow(_ id: String) {
        DispatchQueue.main.async {
            focusedInspectorRow = id
        }
    }

    private static func signedMs(_ ms: Int) -> String {
        ms == 0 ? "0 ms" : "\(ms > 0 ? "+" : "−")\(abs(ms)) ms"
    }

    private static func speedLabel(_ speed: Double) -> String {
        String(format: "%g×", speed)
    }

    private var firstPlayerOptionsRowID: String {
        allowsSeeking ? PlayerOptionsSubPage.speed.rawValue : PlayerOptionsSubPage.sleep.rawValue
    }

    private var firstTrackOptionsRowID: String {
        if let selectedAudioIndex { return "audio.\(selectedAudioIndex)" }
        return audioTrackNames.isEmpty ? "sub.off" : "audio.0"
    }

    // MARK: Gear navigation

    private func openOptionsPage(_ page: PlayerOptionsSubPage, focus rowID: String) {
        withAnimation(.easeInOut(duration: 0.16)) {
            optionsSubPage = page
        }
        focusInspectorRow(rowID)
    }

    private func popOptionsPage() {
        guard let parent = optionsSubPage.parent else {
            showingAspectOptions = false
            return
        }
        let origin = optionsSubPage.rawValue
        withAnimation(.easeInOut(duration: 0.16)) {
            optionsSubPage = parent
        }
        focusInspectorRow(origin)
    }

    private var optionsPageTitle: String {
        let key: String = switch optionsSubPage {
        case .root: "Player Options"
        case .speed: "Playback Speed"
        case .sleep: "Sleep Timer"
        case .quality: "Quality"
        case .aspect: "Aspect Ratio"
        case .boost: "Volume Boost"
        case .fixPlayback: "Fix Playback"
        case .deinterlace: "Deinterlace"
        case .decoder: "Decoder"
        }
        return L10n.t(key, language: lang)
    }

    private var optionsPageSubtitle: String? {
        switch optionsSubPage {
        case .root: return nil
        case .deinterlace, .decoder: return L10n.t("Fix Playback", language: lang)
        default: return L10n.t("Player Options", language: lang)
        }
    }

    // MARK: Gear values

    private var currentSpeedOptionID: String {
        let closest = Self.speedOptions.min(by: { abs($0 - activePlaybackSpeed) < abs($1 - activePlaybackSpeed) }) ?? 1.0
        return String(closest)
    }

    private var currentSleepOptionID: String {
        if sleepAtEndOfPlayback { return "end" }
        guard let remaining = sleepRemainingSeconds, remaining > 0 else { return "0" }
        return String(sleepSelectedMinutes)
    }

    private var sleepValueLabel: String {
        if sleepAtEndOfPlayback {
            return L10n.t(isSeriesPlayback ? "End of Episode" : "End of Movie", language: lang)
        }
        guard let remaining = sleepRemainingSeconds, remaining > 0 else {
            return L10n.t("Off", language: lang)
        }
        let mins = max(1, (remaining + 59) / 60)
        return L10n.format("{1}m left", "\(mins)", language: lang)
    }

    private var aspectRatioOptions: [InspectorOption] {
        [
            InspectorOption(id: "default", title: L10n.t("Auto", language: lang)),
            InspectorOption(id: "16:9", title: "16:9"),
            InspectorOption(id: "crop16:9", title: L10n.t("Fill (Crop)", language: lang)),
            InspectorOption(id: "4:3", title: "4:3"),
            InspectorOption(id: "21:9", title: "21:9")
        ]
    }

    private var showsQualityRow: Bool {
        guard localDownloadedURL == nil else { return false }
        return (siblingVariants.count > 1 && resolveVariantURL != nil) || lowDataActive
    }

    private var qualityOptions: [InspectorOption] {
        let restarts = L10n.t("Restarts stream", language: lang)
        var options: [InspectorOption] = []
        if lowDataActive {
            options.append(InspectorOption(
                id: "dataSaver",
                title: L10n.t("Data Saver", language: lang),
                subtitle: lowDataQualityLabel.map { "\($0) · \(restarts)" } ?? restarts
            ))
        }
        var hasOriginal = false
        if siblingVariants.count > 1, resolveVariantURL != nil {
            for variant in siblingVariants {
                let isOriginal = variant.item.id == playableItemID
                hasOriginal = hasOriginal || isOriginal
                options.append(InspectorOption(
                    id: isOriginal ? "original" : "variant.\(variant.item.id)",
                    title: variant.qualityLabel,
                    subtitle: restarts
                ))
            }
        }
        if !hasOriginal {
            options.insert(
                InspectorOption(
                    id: "original",
                    title: L10n.t(lowDataActive ? "Full Quality" : "Original Stream", language: lang),
                    subtitle: restarts
                ),
                at: lowDataActive ? 1 : 0
            )
        }
        return options
    }

    private var currentQualityOptionID: String {
        if activeVariantOverrideURL != nil, let variantID = activeVariantItemID, variantID != playableItemID {
            return "variant.\(variantID)"
        }
        if lowDataActive && !forceFullQuality && activeVariantOverrideURL == nil {
            return "dataSaver"
        }
        return "original"
    }

    private func applyQuality(_ optionID: String) {
        let isCappedSibling = optionID.hasPrefix("variant.") && lowDataActive && !forceFullQuality
        guard optionID != currentQualityOptionID || isCappedSibling else {
            popOptionsPage()
            return
        }
        let originalLabel = siblingVariants.first(where: { $0.item.id == playableItemID })?.qualityLabel
        switch optionID {
        case "dataSaver":
            forceFullQuality = false
            activeVariantOverrideURL = nil
            activeVariantItemID = playableItemID
            activeVariantLabel = originalLabel
        case "original":
            forceFullQuality = true
            activeVariantOverrideURL = nil
            activeVariantItemID = playableItemID
            activeVariantLabel = originalLabel
        default:
            let variantID = String(optionID.dropFirst("variant.".count))
            guard let variant = siblingVariants.first(where: { $0.item.id == variantID }),
                  let variantURL = resolveVariantURL?(variant.item) else {
                popOptionsPage()
                return
            }
            forceFullQuality = true
            activeVariantItemID = variant.item.id
            activeVariantOverrideURL = variantURL
            activeVariantLabel = variant.qualityLabel
        }
        failedVariantIDs = []
        showingAspectOptions = false
        startPlayback(
            startSeconds: allowsSeeking ? currentSeconds : 0,
            forceFreshLive: !allowsSeeking
        )
    }

    private func deinterlaceLabel(_ mode: String) -> String {
        switch mode {
        case "on": return L10n.t("On", language: lang)
        case "off": return L10n.t("Off", language: lang)
        default: return L10n.t("Auto", language: lang)
        }
    }

    private var playbackHealth: (icon: String, color: Color, short: String, detail: String) {
        if reconnectFailed {
            return ("exclamationmark.octagon.fill", .red, L10n.t("Failed", language: lang), L10n.t("The stream stopped responding. Try Restart Stream or a different Decoder.", language: lang))
        }
        if reconnectTimer.isPending || reconnectAttempt > 0 {
            return ("arrow.triangle.2.circlepath", .orange, L10n.t("Reconnecting", language: lang), L10n.t("Reconnecting to the stream…", language: lang))
        }
        if playerBox.isBuffering || showingStallBufferingMessage {
            return ("hourglass", .yellow, L10n.t("Buffering", language: lang), L10n.t("Buffering… a larger Live Buffer in Settings can help on slow connections.", language: lang))
        }
        var parts: [String] = [L10n.t("Healthy", language: lang)]
        if let firstPicture = playbackDoctor.firstPictureMilliseconds {
            parts.append(L10n.format("started in {1} ms", "\(firstPicture)", language: lang))
        }
        if playbackDoctor.reconnects > 0 {
            parts.append(L10n.format("{1} reconnects", "\(playbackDoctor.reconnects)", language: lang))
        }
        if forceSoftwareDecoder {
            parts.append(L10n.t("Software decoder", language: lang))
        }
        return ("checkmark.seal.fill", .green, L10n.t("Healthy", language: lang), parts.joined(separator: " · "))
    }

    // MARK: Gear inspector

    private var tvPlayerOptionsSheet: some View {
        OzTVModalShell(
            style: .inspector(width: 660),
            title: optionsPageTitle,
            subtitle: optionsPageSubtitle,
            onClose: { popOptionsPage() }
        ) {
            ScrollView(.vertical) {
                optionsPageContent
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .accessibilityIdentifier("tv.player.options")
    }

    private var optionsPageContent: AnyView {
        switch optionsSubPage {
        case .root:
            return AnyView(optionsRootContent)
        case .speed:
            return AnyView(inspectorChecklist(
                Self.speedOptions.map {
                    InspectorOption(id: String($0), title: $0 == 1.0 ? "1× · \(L10n.t("Normal", language: lang))" : Self.speedLabel($0))
                },
                selectedID: currentSpeedOptionID
            ) { id in
                let speed = Double(id) ?? 1.0
                activePlaybackSpeed = speed
                player.rate = Float(speed)
                popOptionsPage()
            })
        case .sleep:
            var options = Self.sleepMinuteOptions.map { minutes in
                InspectorOption(id: String(minutes), title: minutes == 0 ? L10n.t("Off", language: lang) : "\(minutes) min")
            }
            if allowsSeeking {
                options.append(InspectorOption(id: "end", title: L10n.t(isSeriesPlayback ? "End of Episode" : "End of Movie", language: lang)))
            }
            return AnyView(inspectorChecklist(options, selectedID: currentSleepOptionID) { id in
                if id == "end" {
                    sleepAtEndOfPlayback = true
                    sleepSelectedMinutes = 0
                    sleepRemainingSeconds = nil
                } else {
                    let minutes = Int(id) ?? 0
                    sleepAtEndOfPlayback = false
                    sleepSelectedMinutes = minutes
                    sleepRemainingSeconds = minutes > 0 ? minutes * 60 : nil
                }
                popOptionsPage()
            })
        case .quality:
            return AnyView(inspectorChecklist(qualityOptions, selectedID: currentQualityOptionID) { id in
                applyQuality(id)
            })
        case .aspect:
            return AnyView(inspectorChecklist(aspectRatioOptions, selectedID: activeAspectRatio) { id in
                activeAspectRatio = id
                syncVideoGeometry()
                popOptionsPage()
            })
        case .boost:
            return AnyView(inspectorChecklist(
                Self.boostOptions.map { InspectorOption(id: String($0), title: $0 == 100 ? "100% · \(L10n.t("Normal", language: lang))" : "\($0)%") },
                selectedID: String(activeAudioBoostPercent)
            ) { id in
                let boost = Int(id) ?? 100
                activeAudioBoostPercent = boost
                player.audio?.volume = Int32(boost)
                popOptionsPage()
            })
        case .fixPlayback:
            return AnyView(fixPlaybackContent)
        case .deinterlace:
            return AnyView(inspectorChecklist(
                ["auto", "on", "off"].map { InspectorOption(id: $0, title: deinterlaceLabel($0)) },
                selectedID: activeDeinterlaceMode
            ) { id in
                if id != activeDeinterlaceMode {
                    activeDeinterlaceMode = id
                    var runtime = appSettings
                    runtime.deinterlaceMode = id
                    runtime.audioBoostPercent = activeAudioBoostPercent
                    OzVLCPlayerConfig.applyRuntimeSettings(to: player, settings: runtime, isLive: true)
                }
                popOptionsPage()
            })
        case .decoder:
            let restarts = L10n.t("Restarts stream", language: lang)
            return AnyView(inspectorChecklist(
                [
                    InspectorOption(id: "auto", title: L10n.t("Automatic", language: lang), subtitle: restarts),
                    InspectorOption(id: "software", title: L10n.t("Software", language: lang), subtitle: restarts)
                ],
                selectedID: forceSoftwareDecoder ? "software" : "auto"
            ) { id in
                let wantsSoftware = id == "software"
                guard wantsSoftware != forceSoftwareDecoder else {
                    popOptionsPage()
                    return
                }
                forceSoftwareDecoder = wantsSoftware
                showingAspectOptions = false
                startPlayback(
                    startSeconds: allowsSeeking ? currentSeconds : 0,
                    forceFreshLive: !allowsSeeking
                )
            })
        }
    }

    private var optionsRootContent: some View {
        let aspectLabel = aspectRatioOptions.first(where: { $0.id == activeAspectRatio })?.title ?? activeAspectRatio
        let qualityLabel = qualityOptions.first(where: { $0.id == currentQualityOptionID })?.title
            ?? L10n.t("Auto", language: lang)
        let health = playbackHealth
        return VStack(alignment: .leading, spacing: 10) {
            if allowsSeeking {
                inspectorNavRow(
                    id: PlayerOptionsSubPage.speed.rawValue,
                    title: L10n.t("Playback Speed", language: lang),
                    icon: "gauge.with.needle",
                    value: Self.speedLabel(activePlaybackSpeed)
                ) {
                    openOptionsPage(.speed, focus: "opt.\(currentSpeedOptionID)")
                }
            }

            inspectorNavRow(
                id: PlayerOptionsSubPage.sleep.rawValue,
                title: L10n.t("Sleep Timer", language: lang),
                icon: "moon.zzz.fill",
                value: sleepValueLabel
            ) {
                openOptionsPage(.sleep, focus: "opt.\(currentSleepOptionID)")
            }

            if showsQualityRow {
                inspectorNavRow(
                    id: PlayerOptionsSubPage.quality.rawValue,
                    title: L10n.t("Quality", language: lang),
                    icon: "sparkles.tv",
                    value: qualityLabel,
                    valueColor: currentQualityOptionID == "dataSaver" ? .green : nil
                ) {
                    openOptionsPage(.quality, focus: "opt.\(currentQualityOptionID)")
                }
            }

            inspectorNavRow(
                id: PlayerOptionsSubPage.aspect.rawValue,
                title: L10n.t("Aspect Ratio", language: lang),
                icon: "aspectratio.fill",
                value: aspectLabel
            ) {
                openOptionsPage(.aspect, focus: "opt.\(activeAspectRatio)")
            }

            inspectorNavRow(
                id: PlayerOptionsSubPage.boost.rawValue,
                title: L10n.t("Volume Boost", language: lang),
                icon: "speaker.wave.3.fill",
                value: "\(activeAudioBoostPercent)%"
            ) {
                openOptionsPage(.boost, focus: "opt.\(activeAudioBoostPercent)")
            }

            inspectorNavRow(
                id: PlayerOptionsSubPage.fixPlayback.rawValue,
                title: L10n.t("Fix Playback", language: lang),
                icon: "stethoscope",
                value: health.short,
                valueColor: health.color
            ) {
                openOptionsPage(.fixPlayback, focus: allowsSeeking ? "decoder" : "restart")
            }

            Text(L10n.t("Changes apply until you close the player.", language: lang))
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.white.opacity(0.50))
                .padding(.top, 10)
                .padding(.horizontal, 4)
        }
    }

    private var fixPlaybackContent: some View {
        let health = playbackHealth
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: health.icon)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(health.color)
                Text(health.detail)
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(.white.opacity(0.82))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(health.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityElement(children: .combine)
            .padding(.bottom, 4)

            if !allowsSeeking {
                inspectorNavRow(
                    id: "restart",
                    title: L10n.t("Restart Stream", language: lang),
                    icon: "arrow.clockwise",
                    showsChevron: false
                ) {
                    showingAspectOptions = false
                    resetToLiveStream()
                }

                inspectorNavRow(
                    id: PlayerOptionsSubPage.deinterlace.rawValue,
                    title: L10n.t("Deinterlace", language: lang),
                    icon: "lines.measurement.horizontal",
                    value: deinterlaceLabel(activeDeinterlaceMode)
                ) {
                    openOptionsPage(.deinterlace, focus: "opt.\(activeDeinterlaceMode)")
                }
            }

            inspectorNavRow(
                id: PlayerOptionsSubPage.decoder.rawValue,
                title: L10n.t("Decoder", language: lang),
                icon: "cpu",
                value: L10n.t(forceSoftwareDecoder ? "Software" : "Automatic", language: lang),
                subtitle: L10n.t("Restarts stream", language: lang)
            ) {
                openOptionsPage(.decoder, focus: forceSoftwareDecoder ? "opt.software" : "opt.auto")
            }

            inspectorToggleRow(
                id: "diagnostics",
                title: L10n.t("Stream Diagnostics", language: lang),
                icon: "waveform.path.ecg",
                isOn: showDiagnosticsHUD
            ) {
                showDiagnosticsHUD.toggle()
            }
        }
    }

    // MARK: CC inspector

    private func popTrackPage() {
        guard trackSubPage != .root else {
            showingTrackOptions = false
            return
        }
        let origin = trackSubPage.rawValue
        withAnimation(.easeInOut(duration: 0.16)) {
            trackSubPage = .root
        }
        focusInspectorRow(origin)
    }

    private func openTrackPage(_ page: TrackOptionsSubPage) {
        withAnimation(.easeInOut(duration: 0.16)) {
            trackSubPage = page
        }
        focusInspectorRow("\(page.rawValue).reset")
    }

    private func selectAudioTrack(_ index: Int, name: String) {
        guard index < player.audioTracks.count else { return }
        player.audioTracks[index].isSelectedExclusively = true
        selectedAudioIndex = index
        if appSettings.rememberTrackLanguages, let code = TrackLanguageMatcher.inferLanguageCode(from: name) {
            rememberPreferredTrackLanguages(audio: code, subtitle: nil)
        }
    }

    /// Routes remembered languages through the owner so its in-memory settings stay current; falls back to the store.
    private func rememberPreferredTrackLanguages(audio: String?, subtitle: String?) {
        if let onUpdatePreferredTrackLanguages {
            onUpdatePreferredTrackLanguages(audio, subtitle)
            return
        }
        var updated = AppSettingsStore.load()
        if let audio { updated.preferredAudioLanguage = audio }
        if let subtitle { updated.preferredSubtitleLanguage = subtitle }
        AppSettingsStore.save(updated)
    }

    private func selectSubtitleTrack(_ index: Int?, name: String?) {
        if let index {
            guard index < player.textTracks.count else { return }
            player.textTracks[index].isSelectedExclusively = true
            selectedSubtitleIndex = index
            if appSettings.rememberTrackLanguages, let name, let code = TrackLanguageMatcher.inferLanguageCode(from: name) {
                rememberPreferredTrackLanguages(audio: nil, subtitle: code)
            }
        } else {
            player.deselectAllTextTracks()
            selectedSubtitleIndex = nil
            if appSettings.rememberTrackLanguages {
                rememberPreferredTrackLanguages(audio: nil, subtitle: "off")
            }
        }
    }

    private func setAudioDelay(_ ms: Int) {
        activeAudioDelayMs = min(max(ms, -2000), 2000)
        player.currentAudioPlaybackDelay = activeAudioDelayMs * 1000
    }

    private func setSubtitleDelay(_ ms: Int) {
        activeSubtitleDelayMs = min(max(ms, -5000), 5000)
        player.currentVideoSubTitleDelay = activeSubtitleDelayMs * 1000
    }

    private var tvTrackOptionsSheet: some View {
        let title: String = switch trackSubPage {
        case .root: L10n.t("Audio & Subtitles", language: lang)
        case .audioSync: L10n.t("Audio Sync", language: lang)
        case .subtitleSync: L10n.t("Subtitle Sync", language: lang)
        }
        return OzTVModalShell(
            style: .inspector(width: 660),
            title: title,
            subtitle: trackSubPage == .root ? nil : L10n.t("Audio & Subtitles", language: lang),
            onClose: { popTrackPage() }
        ) {
            ScrollView(.vertical) {
                trackPageContent
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        .accessibilityIdentifier("tv.player.tracks")
    }

    private var trackPageContent: AnyView {
        switch trackSubPage {
        case .root:
            return AnyView(trackRootContent)
        case .audioSync:
            return AnyView(syncAdjuster(
                idPrefix: TrackOptionsSubPage.audioSync.rawValue,
                valueMs: activeAudioDelayMs,
                limitMs: 2000,
                smallStep: 50,
                largeStep: 250,
                caption: L10n.t("Positive values delay the audio. Use this when speech doesn't match lips.", language: lang),
                apply: setAudioDelay
            ))
        case .subtitleSync:
            return AnyView(syncAdjuster(
                idPrefix: TrackOptionsSubPage.subtitleSync.rawValue,
                valueMs: activeSubtitleDelayMs,
                limitMs: 5000,
                smallStep: 100,
                largeStep: 500,
                caption: L10n.t("Positive values show subtitles later. Use this when captions appear too early.", language: lang),
                apply: setSubtitleDelay
            ))
        }
    }

    private var trackRootContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            inspectorSectionHeader(L10n.t("Audio Track", language: lang))
            if audioTrackNames.isEmpty {
                inspectorEmptyNote(L10n.t("No audio tracks reported by this stream yet.", language: lang))
            }
            ForEach(Array(audioTrackNames.enumerated()), id: \.offset) { index, name in
                inspectorCheckRow(id: "audio.\(index)", title: name, isSelected: selectedAudioIndex == index) {
                    selectAudioTrack(index, name: name)
                }
            }

            inspectorSectionHeader(L10n.t("Subtitles", language: lang))
                .padding(.top, 10)
            inspectorCheckRow(id: "sub.off", title: L10n.t("Off", language: lang), isSelected: selectedSubtitleIndex == nil) {
                selectSubtitleTrack(nil, name: nil)
            }
            ForEach(Array(subtitleTrackNames.enumerated()), id: \.offset) { index, name in
                inspectorCheckRow(id: "sub.\(index)", title: name, isSelected: selectedSubtitleIndex == index) {
                    selectSubtitleTrack(index, name: name)
                }
            }

            inspectorSectionHeader(L10n.t("Sync", language: lang))
                .padding(.top, 10)
            inspectorNavRow(
                id: TrackOptionsSubPage.audioSync.rawValue,
                title: L10n.t("Audio Sync", language: lang),
                icon: "waveform",
                value: Self.signedMs(activeAudioDelayMs)
            ) {
                openTrackPage(.audioSync)
            }
            inspectorNavRow(
                id: TrackOptionsSubPage.subtitleSync.rawValue,
                title: L10n.t("Subtitle Sync", language: lang),
                icon: "captions.bubble",
                value: Self.signedMs(activeSubtitleDelayMs)
            ) {
                openTrackPage(.subtitleSync)
            }

            inspectorNavRow(
                id: "findSubtitles",
                title: L10n.t("Find Subtitles Online…", language: lang),
                icon: "magnifyingglass",
                showsChevron: false
            ) {
                showExternalSubtitlesSheet = true
                showingTrackOptions = false
            }
            .padding(.top, 10)
        }
    }

    private func syncAdjuster(
        idPrefix: String,
        valueMs: Int,
        limitMs: Int,
        smallStep: Int,
        largeStep: Int,
        caption: String,
        apply: @escaping (Int) -> Void
    ) -> some View {
        VStack(spacing: 22) {
            VStack(spacing: 6) {
                Text(Self.signedMs(valueMs))
                    .font(.system(size: 76, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(valueMs == 0 ? .white : theme.accent)
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.12), value: valueMs)
                Text("±\(limitMs) ms")
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.45))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .accessibilityElement(children: .combine)

            HStack(spacing: 8) {
                syncStepButton(id: "\(idPrefix).-\(largeStep)", label: "−\(largeStep)", width: 80) {
                    apply(valueMs - largeStep)
                }
                syncStepButton(id: "\(idPrefix).-\(smallStep)", label: "−\(smallStep)", width: 80) {
                    apply(valueMs - smallStep)
                }
                syncStepButton(id: "\(idPrefix).reset", label: L10n.t("Reset (0 ms)", language: lang), width: 144) {
                    apply(0)
                }
                syncStepButton(id: "\(idPrefix).+\(smallStep)", label: "+\(smallStep)", width: 80) {
                    apply(valueMs + smallStep)
                }
                syncStepButton(id: "\(idPrefix).+\(largeStep)", label: "+\(largeStep)", width: 80) {
                    apply(valueMs + largeStep)
                }
            }
            .frame(maxWidth: .infinity)
            .environment(\.layoutDirection, .leftToRight)
            .focusSection()

            Text(caption)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.white.opacity(0.58))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
        }
        .padding(.top, 6)
    }

    private func syncStepButton(id: String, label: String, width: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(width: width)
        }
        .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 8, verticalPadding: 14, focusScale: 1.06))
        .focused($focusedInspectorRow, equals: id)
        .accessibilityIdentifier("tv.player.tracks.\(id)")
    }

    // MARK: Inspector rows

    private func inspectorSectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 18, weight: .heavy, design: .rounded))
            .tracking(lang.isRTL ? 0 : 1.2)
            .foregroundStyle(theme.accent)
            .padding(.horizontal, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private func inspectorEmptyNote(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 20, weight: .medium))
            .foregroundStyle(.white.opacity(0.50))
            .padding(.horizontal, 4)
            .padding(.vertical, 6)
    }

    private func inspectorChecklist(
        _ options: [InspectorOption],
        selectedID: String?,
        onSelect: @escaping (String) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(options) { option in
                inspectorCheckRow(
                    id: "opt.\(option.id)",
                    title: option.title,
                    subtitle: option.subtitle,
                    isSelected: option.id == selectedID
                ) {
                    onSelect(option.id)
                }
            }
        }
    }

    private func inspectorCheckRow(
        id: String,
        title: String,
        subtitle: String? = nil,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: "checkmark")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(theme.accent)
                    .opacity(isSelected ? 1 : 0)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 24, weight: isSelected ? .bold : .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 16, verticalPadding: 12, focusScale: 1.015))
        .focused($focusedInspectorRow, equals: id)
        .accessibilityIdentifier("tv.player.inspector.\(id)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func inspectorNavRow(
        id: String,
        title: String,
        icon: String,
        value: String = "",
        valueColor: Color? = nil,
        subtitle: String? = nil,
        showsChevron: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(theme.accent)
                    .frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 24, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(.white.opacity(0.52))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 10)
                if !value.isEmpty {
                    Text(value)
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(valueColor ?? .white.opacity(0.72))
                        .lineLimit(1)
                }
                if showsChevron {
                    Image(systemName: "chevron.forward")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white.opacity(0.45))
                }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 18, verticalPadding: 13, focusScale: 1.015))
        .focused($focusedInspectorRow, equals: id)
        .accessibilityIdentifier("tv.player.inspector.\(id)")
    }

    private func inspectorToggleRow(
        id: String,
        title: String,
        icon: String,
        isOn: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 23, weight: .semibold))
                    .foregroundStyle(theme.accent)
                    .frame(width: 32)
                Text(title)
                    .font(.system(size: 24, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Spacer(minLength: 10)
                Text(L10n.t(isOn ? "On" : "Off", language: lang))
                    .font(.system(size: 21, weight: .bold, design: .rounded))
                    .foregroundStyle(isOn ? Color.black.opacity(0.85) : .white.opacity(0.70))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(isOn ? theme.accent : Color.white.opacity(0.12)))
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(OzButtonStyle(variant: .secondary, cornerRadius: 14, horizontalPadding: 18, verticalPadding: 13, focusScale: 1.015))
        .focused($focusedInspectorRow, equals: id)
        .accessibilityIdentifier("tv.player.inspector.\(id)")
        .accessibilityValue(L10n.t(isOn ? "On" : "Off", language: lang))
    }

    private func bottomQueueShelf(onSelect: @escaping (StreamItem) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Label(drawerTitle, systemImage: drawerIcon)
                    .font(.system(size: 25, weight: .bold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                Text("\(drawerItems.count)")
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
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
                                                    .font(.system(size: 34, weight: .semibold))
                                                    .foregroundStyle(.white.opacity(0.32))
                                            }
                                            .frame(width: 276, height: 155)
                                            .clipped()
                                        } else {
                                            Image(systemName: isSeriesPlayback ? "film" : "tv")
                                                .font(.system(size: 34, weight: .semibold))
                                                .foregroundStyle(.white.opacity(0.32))
                                                .frame(width: 276, height: 155)
                                        }

                                        HStack(spacing: 6) {
                                            Text(isSeriesPlayback ? String(format: "E%02d", number) : String(format: "%02d", number))
                                                .font(.system(size: 18, weight: .heavy, design: .rounded))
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
                                                        .font(.system(size: 16, weight: .heavy, design: .rounded))
                                                        .foregroundStyle(.white)
                                                }
                                                .padding(.horizontal, 7)
                                                .padding(.vertical, 3)
                                                .background((isSeriesPlayback ? accentRed : Color.black.opacity(0.78)), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                                            }
                                        }
                                        .padding(9)
                                    }
                                    .frame(width: 276, height: 155)
                                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .stroke(
                                                isCardFocused ? Color.white : (isCurrent ? accentRed.opacity(0.9) : Color.white.opacity(0.14)),
                                                lineWidth: isCardFocused ? 3.5 : (isCurrent ? 2 : 1)
                                            )
                                    )

                                    Text(label)
                                        .font(.system(size: 23, weight: isCardFocused || isCurrent ? .bold : .medium))
                                        .foregroundStyle(isCardFocused ? .white : .white.opacity(0.86))
                                        .lineLimit(1)
                                        .frame(width: 276, alignment: .leading)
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
                                .font(.system(size: 25, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                            if let deltaSec, abs(deltaSec) >= 1 {
                                Text("\(deltaSec >= 0 ? "+" : "-")\(Self.formatClock(abs(deltaSec)))")
                                    .font(.system(size: 21, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(accentRed)
                            }
                        }
                        if let activeChapterName, !activeChapterName.isEmpty {
                            Text(activeChapterName)
                                .font(.system(size: 19, weight: .semibold))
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
