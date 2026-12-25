import AVFoundation
import CoreSpotlight
import SwiftUI
import UIKit
import UserNotifications

private final class OzNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = OzNotificationDelegate()

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let info = response.notification.request.content.userInfo
        let channelName = (info["channelName"] as? String) ?? ""
        let channelID = (info["channelID"] as? String) ?? ""
        let providerScopeKey = (info["providerScopeKey"] as? String) ?? ""
        guard !channelName.isEmpty || !channelID.isEmpty else { return }
        await MainActor.run {
            NotificationCenter.default.post(
                name: OzOTVLaunchNotification.playChannelName,
                object: nil,
                userInfo: [
                    "channelName": channelName,
                    "channelID": channelID,
                    "providerScopeKey": providerScopeKey
                ]
            )
        }
    }
}

@main
struct OzOTViOSApp: App {
    @UIApplicationDelegateAdaptor(IOSWatchOrientationDelegate.self) private var orientationDelegate

    init() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
        UNUserNotificationCenter.current().delegate = OzNotificationDelegate.shared
    }

    var body: some Scene {
        WindowGroup {
            IOSRootView()
                .preferredColorScheme(.dark)
        }
    }
}

private enum IOSTab: Hashable {
    case home, live, movies, series, settings
}

private struct IOSCategoryRoute: Hashable {
    let section: LibrarySection
    let category: ProviderCategory
}

/// Debounced off-main-thread search host so typing on iPhone never blocks `@MainActor` across 50k+ catalog items.
private struct IOSAsyncSearchResultsContainer<Content: View>: View {
    let query: String
    let scope: LibrarySearchScope
    let store: IPTVStore
    let hiddenCategoryKeys: Set<String>
    let kidsMode: Bool
    @ViewBuilder let content: ([LibrarySearchResult], [LiveBroadcastMatch]) -> Content

    @State private var results: [LibrarySearchResult] = []
    @State private var liveBroadcasts: [LiveBroadcastMatch] = []
    @State private var completedSearchKey: SearchKey?

    private struct SearchKey: Equatable {
        let query: String
        let section: LibrarySection?
        let libraryDate: Date?
        let hiddenCategoryKeys: Set<String>
        let kidsMode: Bool
        let guideDate: Date?
        let guideLinks: [String: String]
        let guideOffset: Int
        let channelOffsets: [String: Int]
    }

    private var taskKey: SearchKey {
        let section: LibrarySection? = switch scope {
        case .library: nil
        case .section(let section): section
        }
        let includesGuide = section == nil || section == .live
        return SearchKey(
            query: query, section: section, libraryDate: store.lastLibrarySyncDate,
            hiddenCategoryKeys: hiddenCategoryKeys, kidsMode: kidsMode,
            guideDate: includesGuide ? store.epgLastSyncedAt : nil,
            guideLinks: includesGuide ? store.linkedEPGChannelByStreamID : [:],
            guideOffset: includesGuide ? store.providerEPGOffsetMinutes : 0,
            channelOffsets: includesGuide ? store.channelEPGOffsets : [:]
        )
    }

    var body: some View {
        let key = taskKey
        Group {
            if completedSearchKey != key {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                content(results, liveBroadcasts)
            }
        }
        .task(id: key) {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            let itemsSnapshot = store.items
            let hidden = hiddenCategoryKeys
            let mediaSnapshot = store.mediaInfoCache
            let currentScope = scope
            let q = key.query
            let programmeSearch = (key.section == nil || key.section == .live)
                ? store.makeLiveProgrammeSearch(query: q, hiddenCategoryKeys: hidden, kidsMode: kidsMode, limit: 16)
                : nil
            let search = Task.detached(priority: .userInitiated) {
                let titles = currentScope.results(
                    matching: q,
                    items: itemsSnapshot,
                    hiddenCategoryKeys: hidden,
                    mediaInfoCache: mediaSnapshot
                )
                let broadcasts: [LiveBroadcastMatch] = Task.isCancelled ? [] : programmeSearch?() ?? []
                return (titles, broadcasts)
            }
            let (computed, broadcasts) = await withTaskCancellationHandler {
                await search.value
            } onCancel: {
                search.cancel()
            }
            guard !Task.isCancelled else { return }
            results = computed
            liveBroadcasts = broadcasts
            completedSearchKey = key
        }
    }
}

struct IOSMovieRoute: Hashable {
    let movie: StreamItem
    let queue: [StreamItem]
}

struct IOSSeriesRoute: Hashable {
    let series: StreamItem
}

private struct IOSInSightQuery: Identifiable {
    let person: InSightPerson
    let excludingItemID: String?
    var id: String { "\(person.id)|\(excludingItemID ?? "")" }
}

private struct IOSQuickDetailSelection: Identifiable {
    let section: LibrarySection
    let item: StreamItem
    var id: String { "\(section.id)-\(item.id)" }
}

@MainActor
private struct IOSRootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var credentials: ProviderCredentials = UITestLaunchConfig.isEnabled ? .empty : ProviderCredentialsStore.load()
    @State private var syncWithICloud = !UITestLaunchConfig.isEnabled && ProviderCredentialsStore.isICloudSyncEnabled()
    @State private var appSettings: AppSettings = UITestLaunchConfig.isEnabled ? .default : AppSettingsStore.load()
    @State private var networkMonitor = NetworkConstrainedMonitor()
    @State private var store = IPTVStore()
    @State private var userStore = UserLibraryStore()
    @State private var downloadManager = DownloadManager()
    @State private var lanSync = NearbyProviderSync()

    @State private var selectedTab: IOSTab = .home
    @State private var didApplyStartTab = false
    @State private var isPreparingLaunchExperience = true
    @State private var launchProgress: Double = 0.08
    @State private var launchStatusText = "Loading library…"
    @State private var showingProviderSheet = false
    @State private var showingFavouritesSheet = false
    @State private var showingDownloadsSheet = false
    @State private var showingWatchHistorySheet = false
    @State private var confirmClearHistory = false
    @State private var showingTasteOnboarding = false
    @State private var showingTVGuide = false
    @State private var showingCustomLists = false
    @State private var showingProfilesSheet = false
    @State private var didShowProfilePickerOnLaunch = false
    @State private var showFavouritesAfterLaunchProfilePicker = false
    @State private var showingCompanionRemote = false
    @State private var showingSwipeToCouch = false
    @State private var showingNoConciergeMatch = false
    @State private var selectedSmartHub: SmartHubMatch?
    @State private var selectedInSightQuery: IOSInSightQuery?
    @State private var quickDetailSelection: IOSQuickDetailSelection?
    @State private var activePlayback: IOSPlaybackSession?
    @State private var providerSwitchTask: Task<SavedProviderIssue?, Never>?
    @State private var pinMode: IOSPINPromptSheet.Mode?
    @State private var pendingUnlockedAction: (() -> Void)?
    @State private var didUnlockPIN = false
    @State private var pendingSavedPlayback: (() -> Void)?

    @State private var homeSearchText = ""
    @State private var searchSectionFilter: LibrarySection? = nil
    @State private var favouritesSectionFilter: LibrarySection? = nil
    @State private var liveSearchText = ""
    @State private var moviesSearchText = ""
    @State private var seriesSearchText = ""
    @State private var showHiddenLive = false
    @State private var showHiddenMovies = false
    @State private var showHiddenSeries = false

    private var activeLanguage: AppLanguage {
        (AppLanguage(rawValue: appSettings.appLanguage) ?? .system).resolved()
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

    private func t(_ key: String) -> String { L10n.t(key, language: activeLanguage) }

    private var useIPadSidebar: Bool {
        UIDevice.current.userInterfaceIdiom == .pad && horizontalSizeClass == .regular
    }

    @ViewBuilder
    private var mainNavigationShell: some View {
        if useIPadSidebar {
            // Native collapsible sidebar layout on iPad only (keeps TabView on iPhone Pro Max landscape)
            NavigationSplitView {
                List {
                    Section(t("Browse")) {
                        sidebarRow(.home, title: t("Home"), icon: "house.fill")
                        sidebarRow(.live, title: t("Live TV"), icon: "dot.radiowaves.left.and.right")
                        sidebarRow(.movies, title: t("Movies"), icon: "film.fill")
                        sidebarRow(.series, title: t("Series"), icon: "tv.fill")
                    }
                    Section(t("Live Tools")) {
                        if store.isTVGuideEnabled(for: credentials) {
                            Button { showingTVGuide = true } label: {
                                Label(t("TV Guide"), systemImage: "calendar.day.timeline.left")
                            }
                        }
                        Button { showingCustomLists = true } label: {
                            Label(t("Custom Channel Lists"), systemImage: "list.star")
                        }
                    }
                    Section(t("Library")) {
                        Button { showingDownloadsSheet = true } label: {
                            Label(t("Downloads"), systemImage: "arrow.down.circle.fill")
                        }
                        Button { showingFavouritesSheet = true } label: {
                            Label(t("Favourites"), systemImage: "heart.fill")
                        }
                        Button { showingProfilesSheet = true } label: {
                            Label(userStore.activeProfile.name, systemImage: userStore.activeProfile.avatarSymbol)
                        }
                        sidebarRow(.settings, title: t("Settings"), icon: "gearshape.fill")
                    }
                }
                .navigationTitle("OzOTV")
            } detail: {
                switch selectedTab {
                case .home:
                    homeStack
                case .live:
                    sectionTab(.live, icon: "dot.radiowaves.left.and.right", searchText: $liveSearchText, showHidden: $showHiddenLive)
                case .movies:
                    sectionTab(.movies, icon: "film.fill", searchText: $moviesSearchText, showHidden: $showHiddenMovies)
                case .series:
                    sectionTab(.series, icon: "tv.fill", searchText: $seriesSearchText, showHidden: $showHiddenSeries)
                case .settings:
                    settingsStack
                }
            }
        } else {
            TabView(selection: $selectedTab) {
                homeStack
                    .tabItem { Label(t("Home"), systemImage: "house.fill") }
                    .tag(IOSTab.home)

                sectionTab(.live, icon: "dot.radiowaves.left.and.right", searchText: $liveSearchText, showHidden: $showHiddenLive)
                    .tag(IOSTab.live)

                sectionTab(.movies, icon: "film.fill", searchText: $moviesSearchText, showHidden: $showHiddenMovies)
                    .tag(IOSTab.movies)

                sectionTab(.series, icon: "tv.fill", searchText: $seriesSearchText, showHidden: $showHiddenSeries)
                    .tag(IOSTab.series)

                settingsStack
                    .tabItem { Label(t("Settings"), systemImage: "gearshape.fill") }
                    .tag(IOSTab.settings)
            }
        }
    }

    private func sidebarRow(_ tab: IOSTab, title: String, icon: String) -> some View {
        Button {
            selectedTab = tab
        } label: {
            HStack {
                Label(title, systemImage: icon)
                Spacer()
                if selectedTab == tab {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(activeTheme.accent)
                }
            }
        }
        .foregroundStyle(selectedTab == tab ? activeTheme.accent : .primary)
    }

    private var homeStack: some View {
        NavigationStack {
            homeView
                .navigationDestination(for: IOSMovieRoute.self) { route in
                    IOSMovieDetailView(
                        movie: route.movie,
                        queue: route.queue,
                        store: store,
                        userStore: userStore,
                        downloadManager: downloadManager,
                        credentials: credentials,
                        appSettings: appSettings,
                        onPlay: { item, queue, override in
                            launchPlayback(section: .movies, item: item, queue: queue, startOverride: override)
                        },
                        onSelectPerson: { selectedInSightQuery = IOSInSightQuery(person: $0, excludingItemID: route.movie.id) },
                        onRequirePIN: requireParentalPIN
                    )
                }
                .navigationDestination(for: IOSSeriesRoute.self) { route in
                    IOSSeriesDetailView(
                        series: route.series,
                        store: store,
                        userStore: userStore,
                        downloadManager: downloadManager,
                        credentials: credentials,
                        appSettings: appSettings,
                    onPlayEpisode: { episode, season, queue, seasonMap, override in
                            launchPlayback(
                                section: .series,
                                item: episode,
                                parentSeries: route.series,
                                seasonNumber: season,
                                queue: queue,
                            startOverride: override,
                            episodeSeasonMap: seasonMap
                            )
                        },
                        onSelectPerson: { selectedInSightQuery = IOSInSightQuery(person: $0, excludingItemID: route.series.id) },
                        onRequirePIN: requireParentalPIN
                    )
                }
        }
    }

    private var settingsStack: some View {
        NavigationStack {
            IOSSettingsView(
                settings: $appSettings,
                store: store,
                credentials: credentials,
                preferredLanguages: userStore.tasteProfile.contentLanguages,
                isRefreshingLibrary: store.isLoading,
                lastLibrarySyncDate: store.lastLibrarySyncDate,
                hiddenCategoriesCount: userStore.hiddenCategoryKeys.count,
                watchHistoryCount: userStore.watchHistory.count,
                hasTasteProfile: userStore.tasteProfile.hasCompletedOnboarding || userStore.tasteProfile.hasAnyPreferences,
                tasteSummary: userStore.tasteProfile.summaryText(language: activeLanguage),
                dismissedRecsCount: userStore.tasteProfile.dismissedItemIDs.count,
                onEditProvider: { showingProviderSheet = true },
                onUpdateGlobalEPGOffset: { nextOffset in
                    var updated = credentials
                    updated.epgOffsetMinutes = nextOffset
                    credentials = updated
                    store.providerEPGOffsetMinutes = nextOffset
                    ProviderCredentialsStore.save(updated, syncWithICloud: syncWithICloud)
                    SavedProvidersStore.upsert(credentials: updated, syncToICloud: syncWithICloud)
                },
                onManageProfiles: { showingProfilesSheet = true },
                onConfigureTaste: { showingTasteOnboarding = true },
                onResetDismissedRecs: {
                    userStore.resetDismissedRecommendations()
                    userStore.refreshRecommendations(store: store, settings: userStore.effectiveSettingsForProfile(appSettings))
                },
                onSignOutProvider: {
                    providerSwitchTask?.cancel()
                    activePlayback = nil
                    quickDetailSelection = nil
                    selectedSmartHub = nil
                    selectedInSightQuery = nil
                    ProviderCredentialsStore.clear()
                    store.clearLibrary(clearDiskCache: false)
                    credentials = .empty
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
                    refreshLANShareState()
                },
                onConfigurePIN: { pinMode = .configure },
                onRequirePIN: requireParentalPIN,
                onRefreshLibrary: {
                    guard credentials.isComplete else { return }
                    await store.connect(
                        credentials: credentials,
                        forceRefresh: true,
                        refreshIntervalHours: appSettings.libraryRefreshHours
                    )
                },
                onUnhideAllCategories: {
                    userStore.unhideAllCategories()
                    showHiddenLive = false
                    showHiddenMovies = false
                    showHiddenSeries = false
                },
                onOpenWatchHistory: {
                    showingWatchHistorySheet = true
                },
                onClearWatchHistory: {
                    userStore.clearHistory(playbackURLProvider: resolvePlaybackURL)
                },
                activeProfileName: userStore.activeProfile.name,
                lanSync: lanSync,
                onSyncDevicesNow: {
                    await triggerDeviceSyncNow()
                },
                onSetupAppleTV: { peer, code in
                    guard credentials.isComplete else { return false }
                    let bundle = userStore.exportSyncBundle(credentials: credentials, appSettings: appSettings)
                    let payload = OzDeviceSetupPayload(
                        pairingCode: code,
                        credentials: credentials.normalized,
                        bundle: bundle
                    )
                    return await lanSync.sendDeviceSetup(payload, to: peer)
                }
            )
        }
    }

    private var showsLaunchSplash: Bool {
        isPreparingLaunchExperience
            && activePlayback == nil
            && !showingProviderSheet
            && !store.isDemoMode
            && credentials.isComplete
    }

    private var iosLaunchLoadingOverlay: some View {
        let pageNavy = Color(red: 0.035, green: 0.045, blue: 0.075)
        let progress = min(max(launchProgress, 0.06), 1.0)
        return ZStack {
            pageNavy.ignoresSafeArea()
            RadialGradient(
                colors: [activeTheme.accent.opacity(0.22), activeTheme.accent.opacity(0.05), .clear],
                center: .center,
                startRadius: 14,
                endRadius: 240
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [activeTheme.accent, activeTheme.accent.opacity(0.72)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .shadow(color: activeTheme.accent.opacity(0.35), radius: 16, y: 6)
                        Image(systemName: "play.tv.fill")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(pageNavy)
                    }
                    .frame(width: 58, height: 58)

                    Text("OzOTV")
                        .font(.system(size: 44, weight: .black, design: .rounded))
                        .tracking(0.8)
                        .foregroundStyle(.white)
                }

                let providerName = SavedProviderProfile.defaultName(for: credentials)
                if credentials.isComplete, !providerName.isEmpty {
                    Text(providerName)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.72))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.08), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                        .padding(.top, 12)
                }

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
                        .frame(width: max(18, 240 * progress))
                        .shadow(color: activeTheme.accent.opacity(0.55), radius: 8)
                        .animation(.easeOut(duration: 0.22), value: progress)
                }
                .frame(width: 240, height: 5)
                .padding(.top, 30)

                Text(launchStatusText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(1)
                    .padding(.top, 12)
            }
            .padding(28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func iosHomeLaunchArtworkRequests() -> [OzArtworkCache.PrewarmRequest] {
        var requests: [OzArtworkCache.PrewarmRequest] = []
        var seen = Set<String>()
        let cw = appSettings.showContinueWatchingOnHome ? userStore.continueWatching.filter(canResumeSavedItem) : []
        for entry in cw.prefix(6) where seen.insert("cw-\(entry.id)").inserted {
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

    private var rootShellWithPrimarySheets: AnyView {
        AnyView(
        ZStack {
            mainNavigationShell
                .opacity(showsLaunchSplash ? 0 : 1)
                .disabled(showsLaunchSplash)
                .accessibilityHidden(showsLaunchSplash)

            if showsLaunchSplash {
                iosLaunchLoadingOverlay
                    .transition(.opacity)
                    .zIndex(90)
            }
        }
        .tint(activeTheme.accent)
        .environment(\.appLanguage, activeLanguage)
        .environment(\.ozTheme, activeTheme)
        .environment(\.locale, Locale(identifier: activeLanguage.localeIdentifier))
        .environment(\.layoutDirection, activeLanguage.isRTL ? .rightToLeft : .leftToRight)
        .alert(t("No matching titles"), isPresented: $showingNoConciergeMatch) {
            Button(t("Close"), role: .cancel) {}
        } message: {
            Text(t("Try a different pick."))
        }
        .onChange(of: appSettings) { previous, updated in
            if !UITestLaunchConfig.isEnabled {
                AppSettingsStore.save(updated)
            }
            downloadManager.setAllowsCellular(updated.downloadOverCellular)
            if previous.showSmartRecommendations != updated.showSmartRecommendations && updated.showSmartRecommendations {
                userStore.refreshRecommendations(
                    store: store,
                    settings: userStore.effectiveSettingsForProfile(updated),
                    force: true
                )
            }
        }
        .sheet(isPresented: $showingProviderSheet) {
            IOSProviderSheet(
                initialCredentials: credentials,
                initialSync: syncWithICloud,
                lanSync: lanSync,
                isDemoMode: store.isDemoMode,
                activeStats: IOSProviderSheet.ActiveStats(
                    liveCount: store.items[.live]?.count ?? 0,
                    moviesCount: store.items[.movies]?.count ?? 0,
                    seriesCount: store.items[.series]?.count ?? 0,
                    maxConnections: store.accountInfo?.reportedMaxConnections,
                    lastSyncedAt: store.lastLibrarySyncDate
                ),
                onTryDemo: {
                    if store.isDemoMode {
                        providerSwitchTask?.cancel()
                        activePlayback = nil
                        quickDetailSelection = nil
                        selectedSmartHub = nil
                        store.clearLibrary(clearDiskCache: false)
                        userStore.switchProvider(
                            toScopeKey: ProviderScopeKey.make(from: credentials),
                            providerName: SavedProviderProfile.defaultName(for: credentials),
                            newCatalog: [:],
                            downloadManager: downloadManager,
                            iptvStore: store,
                            credentials: credentials,
                            settings: appSettings,
                            showNotice: false,
                            playbackURLProvider: resolvePlaybackURL
                        )
                    } else {
                        activateDemoMode()
                    }
                },
                onRemoveProvider: handleRemovedSavedProvider
            ) { request, shouldSync in
                await saveProviderCredentials(request.credentials, syncWithICloud: shouldSync, management: request)?.value
            }
            .environment(\.appLanguage, activeLanguage)
            .environment(\.ozTheme, activeTheme)
        }
        .sheet(isPresented: $showingFavouritesSheet, onDismiss: playPendingSavedItem) {
            favouritesSheet
                .environment(\.appLanguage, activeLanguage)
                .environment(\.ozTheme, activeTheme)
        }
        .sheet(isPresented: $showingWatchHistorySheet, onDismiss: playPendingSavedItem) {
            watchHistorySheet
                .environment(\.appLanguage, activeLanguage)
                .environment(\.ozTheme, activeTheme)
        }
        .sheet(isPresented: $showingDownloadsSheet, onDismiss: playPendingSavedItem) {
            IOSDownloadsSheet(downloadManager: downloadManager) { entry in
                pendingSavedPlayback = { playDownloadedEntry(entry) }
            }
            .environment(\.appLanguage, activeLanguage)
            .environment(\.ozTheme, activeTheme)
        }
        .sheet(isPresented: $showingTVGuide) {
            TVGuideView(
                store: store,
                userLibrary: userStore,
                credentials: credentials,
                onPlayChannel: { channel, _ in
                    launchPlayback(section: .live, item: channel, queue: store.items[.live] ?? [channel], startOverride: nil)
                },
                onPlayCatchUp: { channel, program, catchUpURL in
                    var replayItem = channel
                    replayItem.directSource = catchUpURL
                    let titled = StreamItem(
                        id: "catchup-\(channel.id)-\(Int(program.start.timeIntervalSince1970))",
                        name: "\(channel.name) · \(program.title)",
                        streamID: channel.streamID,
                        categoryID: channel.categoryID,
                        directSource: catchUpURL,
                        artwork: channel.artwork
                    )
                    launchPlayback(section: .movies, item: titled, queue: [titled], startOverride: 0)
                }
            )
            .environment(\.appLanguage, activeLanguage)
            .environment(\.ozTheme, activeTheme)
        }
        )
    }

    private var rootShellWithSheets: AnyView {
        AnyView(
        rootShellWithPrimarySheets
        .sheet(isPresented: $showingCustomLists) {
            CustomChannelListsView(
                store: store,
                userLibrary: userStore,
                credentials: credentials,
                onPlayChannel: { channel, _ in
                    launchPlayback(section: .live, item: channel, queue: store.items[.live] ?? [channel], startOverride: nil)
                }
            )
        }
        .sheet(isPresented: $showingProfilesSheet, onDismiss: {
            if showFavouritesAfterLaunchProfilePicker {
                showFavouritesAfterLaunchProfilePicker = false
                showingFavouritesSheet = true
            }
        }) {
            UserProfilesSheet(
                userLibrary: userStore,
                parentalPIN: appSettings.parentalPIN,
                onPersonalizeProfile: showFavouritesAfterLaunchProfilePicker ? nil : {
                    showingTasteOnboarding = true
                }
            ) { _ in
                userStore.refreshRecommendations(
                    store: store,
                    settings: userStore.effectiveSettingsForProfile(appSettings)
                )
            }
        }
        .sheet(isPresented: $showingTasteOnboarding) {
            IOSTasteOnboardingSheet(
                profileName: userStore.activeProfile.name,
                isKidsProfile: userStore.activeProfile.isKids,
                initialProfile: userStore.tasteProfile,
                defaultLanguageCode: activeLanguage.rawValue,
                libraryItems: store.items,
                categories: store.categories,
                hiddenCategoryKeys: userStore.hiddenCategoryKeys
            ) { updatedProfile, lovedItems in
                userStore.updateTasteProfile(updatedProfile)
                userStore.enrichLovedTitlesInBackground(items: lovedItems, store: store, credentials: credentials)
                userStore.refreshRecommendations(store: store, settings: userStore.effectiveSettingsForProfile(appSettings))
            }
            .environment(\.appLanguage, activeLanguage)
            .environment(\.ozTheme, activeTheme)
        }
        .task(id: "\(store.lastLibrarySyncDate?.timeIntervalSince1970 ?? 0)-\(userStore.activeProfile.id)-\(userStore.tasteProfile.updatedAt.timeIntervalSince1970)-\(userStore.watchHistory.count)-\(userStore.favourites.count)-\(userStore.watchLater.count)-\(userStore.hiddenCategoryKeys.count)-\(appSettings.maxMovieRating)-\(appSettings.hasParentalPIN)") {
            userStore.refreshRecommendations(store: store, settings: userStore.effectiveSettingsForProfile(appSettings))
        }
        .sheet(isPresented: Binding(get: { pinMode != nil }, set: { if !$0 { pinMode = nil } }), onDismiss: {
            let action = didUnlockPIN ? pendingUnlockedAction : nil
            pendingUnlockedAction = nil
            didUnlockPIN = false
            action?()
        }) {
            if let mode = pinMode {
                IOSPINPromptSheet(
                    mode: mode,
                    currentPIN: appSettings.parentalPIN,
                    onSavePIN: { appSettings.parentalPIN = $0 },
                    onRemovePIN: {
                        appSettings.parentalPIN = ""
                        appSettings.maxMovieRating = "all"
                    },
                    onUnlocked: { didUnlockPIN = true }
                )
                .environment(\.appLanguage, activeLanguage)
            }
        }
        .fullScreenCover(item: $activePlayback) { session in
            IOSPlayerView(
                session: session,
                store: store,
                userStore: userStore,
                downloadManager: downloadManager,
                credentials: credentials,
                appSettings: appSettings,
                isLowDataActive: isLowDataActive,
                lanSync: lanSync,
                onUpdatePreferredTrackLanguages: { audio, subtitles in
                    if let audio { appSettings.preferredAudioLanguage = audio }
                    if let subtitles { appSettings.preferredSubtitleLanguage = subtitles }
                },
                urlProvider: { item in
                    resolvePlaybackURL(for: item, section: session.section)
                }
            )
            .environment(\.appLanguage, activeLanguage)
            .environment(\.ozTheme, activeTheme)
        }
        .sheet(isPresented: $showingCompanionRemote) {
            IOSCompanionRemoteSheet(lanSync: lanSync)
                .environment(\.ozTheme, activeTheme)
        }
        .sheet(isPresented: $showingSwipeToCouch) {
            IOSSwipeToCouchSheet(
                store: store,
                userStore: userStore,
                lanSync: lanSync,
                resolvePlaybackURL: resolvePlaybackURL,
                onPlayOnPhone: { sec, item, queue in
                    launchPlayback(section: sec, item: item, queue: queue, startOverride: nil)
                },
                onSentToTV: {
                    if !lanSync.companionTVPeers.isEmpty {
                        showingCompanionRemote = true
                    }
                }
            )
            .environment(\.appLanguage, activeLanguage)
            .environment(\.ozTheme, activeTheme)
        }
        .sheet(item: $selectedSmartHub) { hubMatch in
            SmartHubBrowserSheet(match: hubMatch) { sec, item, queue in
                launchPlayback(section: sec, item: item, queue: queue, startOverride: nil)
            }
            .environment(\.appLanguage, activeLanguage)
            .environment(\.ozTheme, activeTheme)
        }
        .sheet(item: $selectedInSightQuery) { query in
            let initialMatches = InSightEngine.relatedTitles(
                for: query.person.name,
                excludingItemID: query.excludingItemID,
                items: store.items,
                categories: store.categories,
                mediaInfoCache: store.mediaInfoCache,
                hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                kidsMode: userStore.activeProfile.isKids
            )
            InSightPersonCatalogSheet(
                person: query.person,
                matches: initialMatches,
                loadMore: {
                    await store.resolveRelatedTitles(
                        for: query.person.name,
                        excludingItemID: query.excludingItemID,
                        hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                        kidsMode: userStore.activeProfile.isKids
                    )
                }
            ) { sec, item in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    if sec == .movies && !appSettings.showMovieDetailsScreen {
                        launchPlayback(section: .movies, item: item, queue: [item], startOverride: nil)
                    } else {
                        quickDetailSelection = IOSQuickDetailSelection(section: sec, item: item)
                    }
                }
            }
            .environment(\.appLanguage, activeLanguage)
            .environment(\.ozTheme, activeTheme)
        }
        .sheet(item: $quickDetailSelection) { picked in
            NavigationStack {
                Group {
                    if picked.section == .series {
                        IOSSeriesDetailView(
                            series: picked.item,
                            store: store,
                            userStore: userStore,
                            downloadManager: downloadManager,
                            credentials: credentials,
                            appSettings: appSettings,
                            onPlayEpisode: { episode, season, queue, seasonMap, override in
                                quickDetailSelection = nil
                                launchPlayback(
                                    section: .series,
                                    item: episode,
                                    parentSeries: picked.item,
                                    seasonNumber: season,
                                    queue: queue,
                                    startOverride: override,
                                    episodeSeasonMap: seasonMap
                                )
                            },
                            onSelectPerson: { person in
                                quickDetailSelection = nil
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                    selectedInSightQuery = IOSInSightQuery(person: person, excludingItemID: picked.item.id)
                                }
                            },
                            onRequirePIN: requireParentalPIN
                        )
                    } else {
                        IOSMovieDetailView(
                            movie: picked.item,
                            queue: [picked.item],
                            store: store,
                            userStore: userStore,
                            downloadManager: downloadManager,
                            credentials: credentials,
                            appSettings: appSettings,
                            onPlay: { item, queue, override in
                                quickDetailSelection = nil
                                launchPlayback(section: .movies, item: item, queue: queue, startOverride: override)
                            },
                            onSelectPerson: { person in
                                quickDetailSelection = nil
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                    selectedInSightQuery = IOSInSightQuery(person: person, excludingItemID: picked.item.id)
                                }
                            },
                            onRequirePIN: requireParentalPIN
                        )
                    }
                }
                .navigationDestination(for: IOSMovieRoute.self) { route in
                    IOSMovieDetailView(
                        movie: route.movie,
                        queue: route.queue,
                        store: store,
                        userStore: userStore,
                        downloadManager: downloadManager,
                        credentials: credentials,
                        appSettings: appSettings,
                        onPlay: { item, queue, override in
                            quickDetailSelection = nil
                            launchPlayback(section: .movies, item: item, queue: queue, startOverride: override)
                        },
                        onSelectPerson: { person in
                            quickDetailSelection = nil
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                selectedInSightQuery = IOSInSightQuery(person: person, excludingItemID: route.movie.id)
                            }
                        },
                        onRequirePIN: requireParentalPIN
                    )
                }
                .navigationDestination(for: IOSSeriesRoute.self) { route in
                    IOSSeriesDetailView(
                        series: route.series,
                        store: store,
                        userStore: userStore,
                        downloadManager: downloadManager,
                        credentials: credentials,
                        appSettings: appSettings,
                        onPlayEpisode: { episode, season, queue, seasonMap, override in
                            quickDetailSelection = nil
                            launchPlayback(
                                section: .series,
                                item: episode,
                                parentSeries: route.series,
                                seasonNumber: season,
                                queue: queue,
                                startOverride: override,
                                episodeSeasonMap: seasonMap
                            )
                        },
                        onSelectPerson: { person in
                            quickDetailSelection = nil
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                selectedInSightQuery = IOSInSightQuery(person: person, excludingItemID: route.series.id)
                            }
                        },
                        onRequirePIN: requireParentalPIN
                    )
                }
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(t("Close")) { quickDetailSelection = nil }
                    }
                }
            }
            .environment(\.appLanguage, activeLanguage)
            .environment(\.ozTheme, activeTheme)
        }
        )
    }

    var body: some View {
        rootShellWithSheets
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                if activePlayback == nil && !showingDownloadsSheet {
                    iosFloatingDownloadPopup
                }
                if activePlayback == nil && !lanSync.companionTVPeers.isEmpty {
                    IOSCompanionDockBar(lanSync: lanSync) {
                        showingCompanionRemote = true
                    }
                    .padding(.bottom, useIPadSidebar ? 12 : 56)
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSUbiquitousKeyValueStore.didChangeExternallyNotification)) { _ in
            guard syncWithICloud else { return }
            userStore.syncFromICloud(store: store, credentials: credentials)
            Task { await triggerDeviceSyncNow() }
            let synced = ProviderCredentialsStore.load()
            if synced != credentials, synced.isComplete {
                saveProviderCredentials(synced, syncWithICloud: syncWithICloud, showSwitchNotice: true)
            }
        }
        .onChange(of: userStore.syncMutationRevision) { _, _ in
            lanSync.scheduleDebouncedSync(
                credentials: credentials,
                userStore: userStore,
                store: store,
                appSettingsProvider: { appSettings },
                onSettingsUpdated: { updated in appSettings = updated }
            )
        }
        .onChange(of: appSettings) { _, _ in
            lanSync.scheduleDebouncedSync(
                credentials: credentials,
                userStore: userStore,
                store: store,
                appSettingsProvider: { appSettings },
                onSettingsUpdated: { updated in appSettings = updated }
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: OzOTVLaunchNotification.playChannelName)) { note in
            let notifScope = (note.userInfo?["providerScopeKey"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !notifScope.isEmpty && notifScope != userStore.activeProviderScopeKey {
                // Reject stale reminder notifications from a previous provider
                return
            }
            let channelID = (note.userInfo?["channelID"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let query = (note.userInfo?["channelName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let live = store.items[.live] ?? []
            if !channelID.isEmpty, let exact = live.first(where: { $0.id == channelID || $0.streamID == channelID }) {
                launchPlayback(section: .live, item: exact, queue: live, startOverride: nil)
            } else if !query.isEmpty, let match = live.first(where: { $0.name.localizedCaseInsensitiveContains(query) }) {
                launchPlayback(section: .live, item: match, queue: live, startOverride: nil)
            } else if !query.isEmpty {
                selectedTab = .live
                liveSearchText = query
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: OzOTVLaunchNotification.resumeWatchingName)) { _ in
            if let latest = userStore.continueWatching.first(where: canResumeSavedItem) {
                playHistoryEntry(latest, startFromBeginning: false)
            }
        }
        .onContinueUserActivity(CSSearchableItemActionType) { activity in
            guard let id = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return }
            if id.hasPrefix("ozotv-dl::") {
                let dlID = String(id.dropFirst("ozotv-dl::".count))
                if let dl = downloadManager.downloads.first(where: { $0.id == dlID }) {
                    playDownloadedEntry(dl)
                }
            } else if id.hasPrefix("ozotv-fav::") {
                // Scoped format: ozotv-fav::<providerScopeKey>::<profileID>::<sectionID>::<itemID>
                let parts = id.components(separatedBy: "::")
                if parts.count == 5,
                   parts[1] == userStore.activeProviderScopeKey,
                   parts[2] == userStore.activeProfile.id,
                   let fav = userStore.favourites.first(where: { $0.section.id == parts[3] && $0.item.id == parts[4] }),
                   let fresh = store.catalogItem(matching: fav.item, in: fav.section) {
                    if fav.section == .movies {
                        playSavedMovie(fresh, startOverride: nil)
                    } else {
                        launchPlayback(section: fav.section, item: fresh, queue: [fresh], startOverride: nil)
                    }
                }
            }
        }
        .onChange(of: store.lastLibrarySyncDate) { _, savedAt in
            if !UITestLaunchConfig.isEnabled, savedAt != nil {
                userStore.reconcileActiveCatalog(store: store, credentials: credentials)
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard !UITestLaunchConfig.isEnabled else { return }
            guard newPhase == .active else {
                lanSync.stopSharing()
                lanSync.syncExchangeHandler = nil
                lanSync.stopCompanionHost()
                lanSync.stopCompanionBrowsing()
                return
            }
            refreshLANShareState()
            lanSync.startCompanionBrowsing()
            if syncWithICloud {
                userStore.syncFromICloud(store: store, credentials: credentials)
            }
            if !isLowDataActive,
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
                }
            }
            if !isPreparingLaunchExperience {
                userStore.scanNewEpisodesIfNeeded(store: store, credentials: credentials)
            }
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                await triggerDeviceSyncIfDue(maxCooldownSeconds: 15)
            }
        }
        .task {
            downloadManager.setAllowsCellular(appSettings.downloadOverCellular)
            if UITestLaunchConfig.isEnabled {
                store.loadUITestCatalog()
                userStore.seedForUITest(skipHistory: UITestLaunchConfig.skipContinueWatching)
                appSettings.appLanguage = AppLanguage.english.rawValue
                appSettings.hudAutoHideSeconds = 0
                appSettings.showSmartRecommendations = UITestLaunchConfig.enableDiscover
                isPreparingLaunchExperience = false
                return
            }
            syncWithICloud = ProviderCredentialsStore.isICloudSyncEnabled()
            credentials = ProviderCredentialsStore.load()
            if credentials.isComplete && SavedProvidersStore.isRemoved(credentials, includeICloud: syncWithICloud) {
                credentials = .empty
            }
            if credentials.isComplete {
                SavedProvidersStore.upsert(credentials: credentials, syncToICloud: syncWithICloud, onlyIfMissing: true)
            }
            userStore.syncFromICloud(store: store, credentials: credentials)
            userStore.indexSpotlightItems(downloads: downloadManager.downloads)
            refreshLANShareState()
            lanSync.startCompanionBrowsing()
            Task {
                try? await Task.sleep(for: .seconds(2))
                await triggerDeviceSyncIfDue()
            }

            if !didApplyStartTab {
                didApplyStartTab = true
                if !didShowProfilePickerOnLaunch, appSettings.showProfilePickerOnLaunch, userStore.profiles.count > 1 {
                    didShowProfilePickerOnLaunch = true
                    showingProfilesSheet = true
                }
                if appSettings.startScreen == "live" {
                    selectedTab = .live
                } else if appSettings.startScreen == "favourites" {
                    showFavouritesAfterLaunchProfilePicker = showingProfilesSheet
                    showingFavouritesSheet = !showingProfilesSheet
                }
            }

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
                withAnimation(.easeOut(duration: 0.25)) {
                    isPreparingLaunchExperience = false
                }
            }
            if credentials.isComplete {
                let targetScope = ProviderScopeKey.make(from: credentials)
                downloadManager.adoptProviderScope(for: credentials)
                if !userStore.activeProviderScopeKey.isEmpty && userStore.activeProviderScopeKey != targetScope {
                    // Provider changed via iCloud while the app was closed: run full switch cleanup instead of mixing old ephemerals
                    saveProviderCredentials(credentials, syncWithICloud: syncWithICloud, showSwitchNotice: true)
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
                userStore.indexSpotlightItems(downloads: downloadManager.downloads)
                userStore.scanNewEpisodesIfNeeded(store: store, credentials: credentials)

                let artworkRequests = iosHomeLaunchArtworkRequests()
                if !artworkRequests.isEmpty {
                    launchProgress = 0.30
                    launchStatusText = t("Preparing Home artwork…")
                    await OzArtworkCache.shared.prewarm(requests: artworkRequests, timeout: .seconds(5)) { done, total in
                        let fraction = total > 0 ? Double(done) / Double(total) : 1.0
                        launchProgress = 0.30 + (fraction * 0.70)
                        launchStatusText = L10n.format("Preparing Home artwork · {1} of {2}", "\(done)", "\(total)", language: activeLanguage)
                    }
                }
                launchProgress = 1.0
            } else {
                isPreparingLaunchExperience = false
            }
        }
        .alert(
            userStore.pendingProviderSwitchSummary?.headline ?? "",
            isPresented: Binding(
                get: { userStore.pendingProviderSwitchSummary != nil },
                set: { if !$0 { userStore.pendingProviderSwitchSummary = nil } }
            )
        ) {
            Button(t("OK")) {
                userStore.pendingProviderSwitchSummary = nil
            }
        } message: {
            if let summary = userStore.pendingProviderSwitchSummary {
                Text(summary.details.joined(separator: "\n\n"))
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

    // MARK: - Home Screen

    private var homeView: some View {
        let query = homeSearchText.trimmingCharacters(in: .whitespacesAndNewlines)

        return Group {
            if !credentials.isComplete && !store.isDemoMode {
                emptyProviderPrompt
            } else if !query.isEmpty {
                IOSAsyncSearchResultsContainer(
                    query: query,
                    scope: .library,
                    store: store,
                    hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                    kidsMode: userStore.activeProfile.isKids
                ) { hits, broadcasts in
                    searchResultsList(hits, liveBroadcasts: broadcasts)
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        if store.isDemoMode {
                            HStack(spacing: 8) {
                                Image(systemName: "sparkles").foregroundStyle(activeTheme.accent)
                                Text(t("Demo Mode"))
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(activeTheme.accent)
                                Spacer()
                                Button(t("Connect Provider")) {
                                    showingProviderSheet = true
                                }
                                .font(.footnote.weight(.bold))
                            }
                            .padding(12)
                            .background(activeTheme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                            .padding(.horizontal)
                        }
                        if appSettings.showSmartRecommendations {
                            // Opt-in Featured Hero + Swipe Deck / Play Something / Smart Hubs
                            iosFeaturedHeroCard

                            let hubs = store.smartHubs(
                                hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                                kidsMode: userStore.activeProfile.isKids,
                                tasteProfile: userStore.tasteProfile
                            )
                            if !hubs.isEmpty || !(store.items[.movies] ?? []).isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 10) {
                                        Button {
                                            showingSwipeToCouch = true
                                        } label: {
                                            VStack(alignment: .leading, spacing: 6) {
                                                Image(systemName: "rectangle.stack.person.crop.fill")
                                                    .font(.title3.weight(.bold))
                                                    .foregroundStyle(.black)
                                                Text("Swipe Deck")
                                                    .font(.caption.weight(.heavy))
                                                    .foregroundStyle(.black)
                                                    .lineLimit(1)
                                                Text("Tonight's Couch")
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundStyle(.black.opacity(0.72))
                                            }
                                            .padding(11)
                                            .frame(width: 132, height: 78, alignment: .leading)
                                            .background(activeTheme.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        }
                                        .buttonStyle(.plain)

                                        Button {
                                            if let pick = PlaySomethingEngine.pick(
                                                items: store.items,
                                                categories: store.categories,
                                                watchHistory: userStore.watchHistory,
                                                favourites: userStore.favourites,
                                                watchLater: userStore.watchLater,
                                                hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                                                tasteProfile: userStore.tasteProfile,
                                                kidsMode: userStore.activeProfile.isKids,
                                                mediaInfoCache: store.mediaInfoCache
                                            ) {
                                                launchPlayback(section: pick.section, item: pick.primary, queue: pick.queue, startOverride: nil)
                                            } else {
                                                showingNoConciergeMatch = true
                                            }
                                        } label: {
                                            VStack(alignment: .leading, spacing: 6) {
                                                Image(systemName: "shuffle.circle.fill")
                                                    .font(.title3.weight(.bold))
                                                    .foregroundStyle(activeTheme.accent)
                                                Text(t("Play Something"))
                                                    .font(.caption.weight(.heavy))
                                                    .foregroundStyle(.white)
                                                    .lineLimit(1)
                                                Text(t("Instant Pick"))
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundStyle(.secondary)
                                            }
                                            .padding(11)
                                            .frame(width: 126, height: 78, alignment: .leading)
                                            .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                    .strokeBorder(activeTheme.accent.opacity(0.45), lineWidth: 1)
                                            )
                                        }
                                        .buttonStyle(.plain)

                                        ForEach(hubs) { match in
                                            Button {
                                                selectedSmartHub = match
                                            } label: {
                                                SmartHubTile(hub: match.hub, count: match.count, compact: true)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(.horizontal)
                                }
                            }
                        }

                        if store.hasError {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                Text(store.message ?? t("Connection issue"))
                                    .font(.footnote)
                                    .foregroundStyle(.orange)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                            .padding(.horizontal)
                        }

                        let upNext = HomeUpNext(
                            alerts: userStore.activeNewEpisodeAlerts,
                            continueEntries: appSettings.showContinueWatchingOnHome ? userStore.continueWatching.filter(canResumeSavedItem) : [],
                            watchHistory: userStore.watchHistory,
                            findSeries: { store.item(withID: $0, in: .series) }
                        )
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

                        if !upNext.isEmpty {
                            upNextShelf(upNext)
                        }

                        if !liveNow.isEmpty {
                            liveNowShelf(channels: liveNow)
                        }

                        if !myListEntries.isEmpty {
                            myListShelf(entries: myListEntries)
                        }

                        if downloadManager.hasAnyItems {
                            downloadsShelf
                        }

                        if !newMovies.isEmpty {
                            freshReleasesShelf(title: t("New Movies"), icon: "film", section: .movies, items: newMovies)
                        }

                        if !newSeries.isEmpty {
                            freshReleasesShelf(title: t("New Series"), icon: "tv", section: .series, items: newSeries)
                        }

                        if appSettings.showSmartRecommendations {
                            if !userStore.tasteProfile.hasCompletedOnboarding,
                               !userStore.tasteProfile.dismissedOnboardingBanner,
                               !userStore.tasteProfile.hasAnyPreferences,
                               !store.items.values.allSatisfy(\.isEmpty) {
                                VStack(alignment: .leading, spacing: 10) {
                                    HStack(spacing: 10) {
                                        Image(systemName: "wand.and.stars")
                                            .font(.title3.weight(.bold))
                                            .foregroundStyle(activeTheme.accent)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(t("Personalize Your Feed"))
                                                .font(.subheadline.weight(.bold))
                                                .foregroundStyle(.white)
                                            Text(t("Pick your languages, genres, and favorite titles for smarter recommendations across Apple TV and iPhone"))
                                                .font(.caption)
                                                .foregroundStyle(.white.opacity(0.72))
                                        }
                                    }
                                    HStack(spacing: 10) {
                                        Button {
                                            showingTasteOnboarding = true
                                        } label: {
                                            Label(t("Personalize"), systemImage: "sparkles")
                                                .font(.footnote.weight(.bold))
                                        }
                                        .buttonStyle(.borderedProminent)
                                        .tint(activeTheme.accent)
                                        .foregroundStyle(.black)

                                        Button(t("Maybe Later")) {
                                            userStore.dismissOnboardingBanner()
                                        }
                                        .font(.footnote.weight(.semibold))
                                        .buttonStyle(.bordered)
                                    }
                                }
                                .padding(14)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(activeTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .stroke(activeTheme.accent.opacity(0.32), lineWidth: 1)
                                )
                                .padding(.horizontal)
                            }

                            let iosTop10 = store.topTen(
                                hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                                kidsMode: userStore.activeProfile.isKids,
                                tasteProfile: userStore.tasteProfile
                            )
                            if !iosTop10.isEmpty {
                                iosTopTenShelf(title: t("Top 10 in Your Library"), entries: iosTop10)
                            }

                            if !userStore.recommendations.pickedForYou.isEmpty {
                                let pickedTitle = userStore.activeProfile.id == UserProfile.defaultID
                                    ? t("Picked for You")
                                    : L10n.format("Picked for {1}", userStore.activeProfile.name, language: activeLanguage)
                                iosRecommendationShelf(title: pickedTitle, items: userStore.recommendations.pickedForYou)
                            }

                            if !userStore.recommendations.becauseYouWatched.isEmpty,
                               let anchorTitle = userStore.recommendations.becauseYouWatchedTitle {
                                let shelfTitle = userStore.recommendations.becauseIsFavourite
                                    ? L10n.format("Because You Liked {1}", anchorTitle, language: activeLanguage)
                                    : L10n.format("Because You Watched {1}", anchorTitle, language: activeLanguage)
                                iosRecommendationShelf(title: shelfTitle, items: userStore.recommendations.becauseYouWatched)
                            }

                            let iosEditorial = store.editorialShelves(
                                hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                                kidsMode: userStore.activeProfile.isKids,
                                tasteProfile: userStore.tasteProfile
                            )
                            ForEach(iosEditorial.prefix(2)) { shelf in
                                if let firstSec = shelf.items.first?.section {
                                    featuredPosterShelf(
                                        title: t(shelf.title),
                                        section: firstSec,
                                        items: shelf.items.filter { $0.section == firstSec }.map(\.item)
                                    )
                                }
                            }
                        }
                        let hasTitles = store.items.values.contains { !$0.isEmpty }
                        if !hasTitles || (upNext.isEmpty && liveNow.isEmpty && myListEntries.isEmpty && !downloadManager.hasAnyItems) {
                            homeActivityStatus(hasTitles: hasTitles)
                        }
                    }
                    .padding(.vertical, 14)
                }
                .refreshable {
                    await Task { await refreshHomeLibrary() }.value
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ios.home.screen")
        .background(Color(red: 0.04, green: 0.05, blue: 0.08).ignoresSafeArea())
        .navigationTitle("OzOTV")
        .searchable(text: $homeSearchText, prompt: t("Search Live, Movies, Series…"))
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                HStack(spacing: 8) {
                    Button {
                        showingProfilesSheet = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: userStore.activeProfile.avatarSymbol)
                                .foregroundStyle(userStore.activeProfile.isKids ? .orange : activeTheme.accent)
                            if userStore.activeProfile.isKids {
                                Text(userStore.activeProfile.name)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                    .accessibilityLabel(t("Profiles"))
                    if store.isLoading {
                        ProgressView().tint(activeTheme.accent)
                    }
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    showingWatchHistorySheet = true
                } label: {
                    Image(systemName: "clock.arrow.circlepath")
                        .foregroundStyle(userStore.watchHistory.isEmpty ? .primary : activeTheme.accent)
                }
                .accessibilityLabel(t("Watch History"))

                Button {
                    showingDownloadsSheet = true
                } label: {
                    Image(systemName: downloadManager.activeDownloadCount > 0 ? "arrow.down.circle.fill" : "arrow.down.circle")
                        .foregroundStyle(downloadManager.hasAnyItems ? activeTheme.accent : .primary)
                }
                .accessibilityLabel(t("Downloads"))

                if !userStore.favourites.isEmpty {
                    Button {
                        showingFavouritesSheet = true
                    } label: {
                        Image(systemName: "bookmark.fill").foregroundStyle(activeTheme.accent)
                    }
                    .accessibilityLabel(t("My List"))
                }
                Button {
                    showingProviderSheet = true
                } label: {
                    Image(systemName: "server.rack")
                }
            }
        }
    }

    private func homeActivityStatus(hasTitles: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if store.isLoading || userStore.isSwitchingProvider {
                ProgressView(t("Loading your library…"))
            } else {
                Text(t(hasTitles ? "Your Home is Ready" : "No titles to show yet"))
                    .font(.title3.bold())
                Text(t(hasTitles
                    ? "Home will show what you watch and save. Start with Live TV, Movies, or Series."
                    : "Refresh your provider to reload its library."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if !hasTitles {
                    Button(t("Retry")) { Task { await refreshHomeLibrary() } }
                        .buttonStyle(.borderedProminent)
                        .tint(activeTheme.accent)
                    Button(t("Provider Settings")) { showingProviderSheet = true }
                        .buttonStyle(.bordered)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(.horizontal)
    }

    private func refreshHomeLibrary() async {
        guard credentials.isComplete, !store.isDemoMode, !store.isLoading, !userStore.isSwitchingProvider else { return }
        let committedScope = userStore.activeProviderScopeKey
        if !committedScope.isEmpty, committedScope != ProviderScopeKey.make(from: credentials) {
            _ = await saveProviderCredentials(credentials, syncWithICloud: syncWithICloud)?.value
        } else {
            await store.connect(
                credentials: credentials,
                forceRefresh: true,
                refreshIntervalHours: appSettings.libraryRefreshHours,
                lowDataActive: isLowDataActive
            )
        }
    }

    private var emptyProviderPrompt: some View {
        VStack(spacing: 16) {
            Image(systemName: "play.tv.fill")
                .font(.system(size: 56))
                .foregroundStyle(activeTheme.accent)
            Text("OzOTV")
                .font(.largeTitle.bold())
            Text(t("OzOTV is a media player only and does not provide channels, playlists, or subscriptions."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
            Button {
                showingProviderSheet = true
            } label: {
                Label(t("Connect Provider"), systemImage: "plus.circle.fill")
                    .font(.headline)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(activeTheme.accent)
            .foregroundStyle(.black)

            Button {
                activateDemoMode()
            } label: {
                Label(t("Try Demo Streams"), systemImage: "play.rectangle.on.rectangle")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .tint(.white.opacity(0.85))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var iosFeaturedHeroCard: some View {
        let heroCandidate: (section: LibrarySection, item: StreamItem, subtitle: String, resumeEntry: WatchHistoryEntry?)? = {
            if let topPicked = userStore.recommendations.pickedForYou.first(where: { $0.section != .live }) {
                return (topPicked.section, topPicked.item, t(topPicked.reason), userStore.historyEntry(for: topPicked.item.id, in: topPicked.section))
            }
            if let top10 = store.topTen(
                hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                kidsMode: userStore.activeProfile.isKids,
                tasteProfile: userStore.tasteProfile
            ).first {
                return (top10.section, top10.item, t("Top 10 in Your Library"), userStore.historyEntry(for: top10.item.id, in: top10.section))
            }
            if let cw = userStore.continueWatching.first(where: canResumeSavedItem) {
                return (cw.section, cw.item, cw.subtitle, cw)
            }
            if let recent = store.filteredUnwatched(Array((store.items[.movies] ?? []).prefix(40)), in: .movies, tasteProfile: userStore.tasteProfile).first {
                return (.movies, recent, t("Movies"), nil)
            }
            return nil
        }()

        if let hero = heroCandidate {
            let artURLs = store.bestArtworkURLs(for: hero.item, in: hero.section, preferBackdrop: true)
            let matchPct = OzMatchAndClockEngine.matchPercentage(
                for: hero.item,
                section: hero.section,
                categoryName: store.categoryName(for: hero.item, in: hero.section),
                mediaInfo: store.mediaInfoCache["\(hero.section.id)-\(hero.item.id)"],
                tasteProfile: userStore.tasteProfile
            )
            let saved = userStore.isFavourite(hero.item, in: hero.section)
            let cleanTitle = TopShelfEntry.cleanDisplayTitle(hero.item.name)

            ZStack(alignment: .bottomLeading) {
                IOSArtworkImage(
                    url: artURLs.first,
                    fallbackURLs: Array(artURLs.dropFirst()),
                    title: hero.item.name,
                    aspectRatio: 16 / 9
                )

                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.15),
                        .init(color: Color(red: 0.04, green: 0.05, blue: 0.08).opacity(0.75), location: 0.62),
                        .init(color: Color(red: 0.04, green: 0.05, blue: 0.08).opacity(0.96), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text("\(matchPct)% \(t("Match"))")
                            .font(.caption2.weight(.heavy))
                            .foregroundStyle(Color(red: 0.24, green: 0.94, blue: 0.56))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.60), in: Capsule())

                        if let rating = TopShelfEntry.formatRating(hero.item.rating) {
                            Text(rating)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.yellow)
                        }

                        if !hero.subtitle.isEmpty {
                            Text(hero.subtitle)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.76))
                                .lineLimit(1)
                        }
                    }

                    Text(cleanTitle)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)

                    HStack(spacing: 10) {
                        if hero.section == .series {
                            NavigationLink(value: IOSSeriesRoute(series: hero.item)) {
                                Label(hero.resumeEntry != nil ? t("Resume") : t("Watch"), systemImage: "play.fill")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 8)
                                    .background(activeTheme.accent, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        } else {
                            Button {
                                if let resumeEntry = hero.resumeEntry {
                                    playSavedMovie(hero.item, startOverride: resumeEntry.resumeSeconds)
                                } else {
                                    launchPlayback(section: .movies, item: hero.item, queue: [hero.item], startOverride: nil)
                                }
                            } label: {
                                Label(hero.resumeEntry != nil ? t("Resume") : t("Play"), systemImage: "play.fill")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 8)
                                    .background(activeTheme.accent, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        Button {
                            userStore.toggleFavourite(hero.item, in: hero.section, playbackURLProvider: resolvePlaybackURL)
                        } label: {
                            Label(t(saved ? "In My List" : "My List"), systemImage: saved ? "bookmark.fill" : "bookmark")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(saved ? activeTheme.accent : .white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(.white.opacity(0.16), in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Spacer(minLength: 0)

                        if hero.section == .movies {
                            NavigationLink(value: IOSMovieRoute(movie: hero.item, queue: [hero.item])) {
                                Image(systemName: "info.circle")
                                    .font(.title3)
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(16)
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
            )
            .padding(.horizontal)
        }
    }

    private func upNextShelf(_ activity: HomeUpNext) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t("Up Next"))
                .font(.title3.bold())
                .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    if let current = activity.current {
                        upNextEntryCard(current)
                    }
                    ForEach(activity.newEpisodes) { card in
                        let alert = card.alert
                        NavigationLink(value: IOSSeriesRoute(series: card.series)) {
                            VStack(alignment: .leading, spacing: 6) {
                                ZStack(alignment: .topLeading) {
                                    let artURLs = store.bestArtworkURLs(for: card.series, in: .series, preferBackdrop: true)
                                    IOSArtworkImage(
                                        url: artURLs.first,
                                        fallbackURLs: Array(artURLs.dropFirst()),
                                        title: alert.seriesName,
                                        aspectRatio: 16 / 9
                                    )
                                    .frame(width: 210)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                                    Text("+\(alert.newCount) \(t("NEW"))")
                                        .font(.caption2.weight(.heavy))
                                        .foregroundStyle(.black)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color.green, in: Capsule())
                                        .padding(8)
                                }
                                Text(TopShelfEntry.cleanDisplayTitle(alert.seriesName))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                let queued = alert.episodeID.flatMap { id in
                                    userStore.historyEntry(for: alert.seriesID, in: .series).flatMap { $0.playableItem.id == id ? $0.subtitle : nil }
                                }
                                Text(queued ?? "\(alert.latestEpisodeCount) \(t("Episodes"))")
                                    .font(.caption2)
                                    .foregroundStyle(.green)
                                    .lineLimit(1)
                            }
                            .frame(width: 210, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(role: .destructive) {
                                userStore.removeNewEpisodeFromUpNext(alert, playbackURLProvider: resolvePlaybackURL)
                            } label: {
                                Label(t("Remove from Continue Watching"), systemImage: "eye.slash")
                            }
                        }
                    }

                    ForEach(activity.continueEntries.prefix(11)) { entry in
                        upNextEntryCard(entry)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private func upNextEntryCard(_ entry: WatchHistoryEntry) -> some View {
        Button {
            playHistoryEntry(entry, startFromBeginning: false)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .bottomLeading) {
                    let cwArt = store.bestArtworkURLs(for: entry.item, in: entry.section, preferBackdrop: true)
                    IOSArtworkImage(
                        url: entry.episode?.artwork ?? cwArt.first,
                        fallbackURLs: cwArt,
                        title: entry.item.name,
                        aspectRatio: 16 / 9
                    )
                    .frame(width: 210)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                    if let progress = entry.progress, progress > 0.01 {
                        ProgressView(value: progress)
                            .tint(activeTheme.accent)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 6)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if entry.section == .series, let alert = userStore.newEpisodeAlert(for: entry.item.id) {
                        Text("+\(alert.newCount) \(t("NEW"))")
                            .font(.caption2.weight(.heavy))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.green, in: Capsule())
                            .padding(8)
                    }
                }
                Text(entry.item.name)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(entry.subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(width: 210, alignment: .leading)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                playHistoryEntry(entry, startFromBeginning: true)
            } label: {
                Label(t("Start Over"), systemImage: "arrow.counterclockwise")
            }
            Button {
                userStore.markAlreadyWatched(entry.item, in: entry.section, store: store, playbackURLProvider: resolvePlaybackURL)
                userStore.refreshRecommendations(store: store, settings: appSettings)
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

    private func liveNowShelf(channels: [StreamItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(t("Recent & Favourite Channels"), systemImage: "tv")
                .font(.title3.bold())
                .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(channels) { channel in
                        let fav = userStore.isFavourite(channel, in: .live)
                        let catSubtitle = store.categoryName(for: channel, in: .live) ?? t("Live TV")
                        Button {
                            launchPlayback(section: .live, item: channel, queue: channels, startOverride: nil)
                        } label: {
                            HStack(spacing: 10) {
                                IOSArtworkImage(
                                    url: channel.artwork,
                                    title: channel.name,
                                    aspectRatio: 16 / 10,
                                    contentMode: .fit
                                )
                                .frame(width: 54, height: 38)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(channel.name)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                    Text(catSubtitle)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                if fav {
                                    Image(systemName: "bookmark.fill")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(activeTheme.accent)
                                }
                            }
                            .padding(10)
                            .frame(width: 210, alignment: .leading)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button {
                                userStore.toggleFavourite(channel, in: .live, playbackURLProvider: resolvePlaybackURL)
                            } label: {
                                Label(fav ? t("Remove from My List") : t("Add to My List"), systemImage: fav ? "bookmark.slash" : "bookmark")
                            }
                        }
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private func freshReleasesShelf(title: String, icon: String, section: LibrarySection, items: [StreamItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon)
                .font(.title3.bold())
                .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(items) { item in
                        let fav = userStore.isFavourite(item, in: section)
                        Group {
                            if section == .series {
                                NavigationLink(value: IOSSeriesRoute(series: item)) {
                                    posterCard(item, isLive: false, section: .series)
                                        .frame(width: 122)
                                }
                                .buttonStyle(.plain)
                            } else if appSettings.showMovieDetailsScreen {
                                NavigationLink(value: IOSMovieRoute(movie: item, queue: items)) {
                                    posterCard(item, isLive: false, section: .movies)
                                        .frame(width: 122)
                                }
                                .buttonStyle(.plain)
                            } else {
                                Button {
                                    launchPlayback(section: .movies, item: item, queue: items, startOverride: nil)
                                } label: {
                                    posterCard(item, isLive: false, section: .movies)
                                        .frame(width: 122)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .contextMenu {
                            Button {
                                userStore.toggleFavourite(item, in: section, playbackURLProvider: resolvePlaybackURL)
                            } label: {
                                Label(fav ? t("Remove from My List") : t("Add to My List"), systemImage: fav ? "bookmark.slash" : "bookmark")
                            }
                        }
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private func myListShelf(entries: [FavouriteEntry]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(t("My List"), systemImage: "bookmark.fill")
                    .font(.title3.bold())
                Spacer()
                Button(t("See All")) { showingFavouritesSheet = true }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(activeTheme.accent)
            }
            .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    let slice = Array(entries.prefix(20))
                    ForEach(slice) { entry in
                        let sectionQueue = slice.filter { $0.section == entry.section }.map(\.item)
                        posterNavItem(entry.item, section: entry.section, queue: sectionQueue)
                            .frame(width: 112)
                            .contextMenu {
                                Button(role: .destructive) {
                                    userStore.toggleFavourite(entry.item, in: entry.section, playbackURLProvider: resolvePlaybackURL)
                                } label: {
                                    Label(t("Remove from My List"), systemImage: "bookmark.slash")
                                }
                                if entry.section == .movies && !downloadManager.isDownloaded(section: .movies, itemID: entry.item.id) {
                                    Button {
                                        let remote = store.playbackURL(for: entry.item, section: .movies, server: credentials.server, username: credentials.username, password: credentials.password)
                                        downloadManager.enqueueDownload(section: .movies, item: entry.item, url: remote)
                                    } label: {
                                        Label(t("Download"), systemImage: "arrow.down.circle")
                                    }
                                }
                                Button {
                                    userStore.markAlreadyWatched(entry.item, in: entry.section, store: store, playbackURLProvider: resolvePlaybackURL)
                                    userStore.refreshRecommendations(store: store, settings: appSettings)
                                } label: {
                                    Label(t("Already Watched"), systemImage: "checkmark.circle")
                                }
                            }
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private var downloadsShelf: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(t("Downloads"), systemImage: "arrow.down.circle.fill")
                    .font(.title3.bold())
                Spacer()
                Button(t("See All")) {
                    showingDownloadsSheet = true
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(activeTheme.accent)
            }
            .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(downloadManager.activeJobs) { job in
                        Button {
                            showingDownloadsSheet = true
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                IOSArtworkImage(
                                    url: job.parentSeries?.artwork ?? job.item.artwork,
                                    fallbackURLs: [job.item.artwork, job.parentSeries?.backdrop, job.item.backdrop],
                                    title: (job.parentSeries ?? job.item).name,
                                    aspectRatio: 2 / 3
                                )
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                ProgressView(value: job.progress)
                                    .tint(activeTheme.accent)
                                Text(job.displayTitle)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                            }
                            .frame(width: 116)
                        }
                        .buttonStyle(.plain)
                    }

                    ForEach(downloadManager.downloads) { entry in
                        Button {
                            playDownloadedEntry(entry)
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                IOSArtworkImage(
                                    url: downloadManager.localArtworkURL(for: entry) ?? entry.item.artwork ?? entry.parentSeries?.artwork,
                                    fallbackURLs: [entry.item.artwork, entry.parentSeries?.artwork, entry.parentSeries?.backdrop, entry.item.backdrop],
                                    title: (entry.parentSeries ?? entry.item).name,
                                    aspectRatio: 2 / 3
                                )
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                Text(entry.displayTitle)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.white)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                Text("\(t("Offline")) · \(entry.formattedSize)")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.green)
                            }
                            .frame(width: 116)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(role: .destructive) {
                                downloadManager.deleteDownload(id: entry.id)
                            } label: {
                                Label(t("Delete Download"), systemImage: "trash")
                            }
                        }
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private func iosRecommendationShelf(title: String, items: [RecommendationItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.title3.bold())
                .lineLimit(1)
                .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(items) { rec in
                        let queue = items.filter { $0.section == rec.section }.map(\.item)
                        let isFav = userStore.isFavourite(rec.item, in: rec.section)
                        VStack(alignment: .leading, spacing: 4) {
                            posterNavItem(rec.item, section: rec.section, queue: queue)
                            HStack(spacing: 4) {
                                Text(t(rec.reason))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(activeTheme.accent)
                                    .lineLimit(1)
                                if let rating = TopShelfEntry.formatRating(rec.item.rating) {
                                    Text("★\(rating)")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.yellow)
                                }
                            }
                        }
                        .frame(width: 116)
                        .contextMenu {
                            Button {
                                userStore.recordTasteReaction(item: rec.item, section: rec.section, reaction: .loved, mediaInfo: store.mediaInfoCache[rec.id])
                                userStore.enrichLovedTitlesInBackground(items: [(rec.section, rec.item)], store: store, credentials: credentials)
                                userStore.refreshRecommendations(store: store, settings: userStore.effectiveSettingsForProfile(appSettings))
                            } label: {
                                Label(t("Loved it"), systemImage: "sparkles")
                            }
                            Button {
                                userStore.toggleFavourite(rec.item, in: rec.section, playbackURLProvider: { target, sec in
                                    store.playbackURL(for: target, section: sec, server: credentials.server, username: credentials.username, password: credentials.password)
                                })
                            } label: {
                                Label(isFav ? t("Remove from My List") : t("Add to My List"), systemImage: isFav ? "bookmark.slash" : "bookmark")
                            }
                            if rec.section == .movies && !downloadManager.isDownloaded(section: .movies, itemID: rec.item.id) {
                                Button {
                                    let remote = store.playbackURL(for: rec.item, section: .movies, server: credentials.server, username: credentials.username, password: credentials.password)
                                    downloadManager.enqueueDownload(section: .movies, item: rec.item, url: remote)
                                } label: {
                                    Label(t("Download"), systemImage: "arrow.down.circle")
                                }
                            }
                            Button {
                                userStore.markAlreadyWatched(rec.item, in: rec.section, store: store, playbackURLProvider: resolvePlaybackURL)
                                userStore.refreshRecommendations(store: store, settings: appSettings)
                            } label: {
                                Label(t("Already Watched"), systemImage: "checkmark.circle")
                            }
                            Button(role: .destructive) {
                                userStore.dismissRecommendation(rec.item, in: rec.section, store: store)
                                userStore.refreshRecommendations(store: store, settings: appSettings)
                            } label: {
                                Label(t("Not Interested"), systemImage: "hand.thumbsdown")
                            }
                        }
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private func iosTopTenShelf(title: String, entries: [TopTenEntry]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.title3.bold())
                .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: 14) {
                    ForEach(entries) { entry in
                        let queue = entries.filter { $0.section == entry.section }.map(\.item)
                        HStack(alignment: .bottom, spacing: -10) {
                            Text("\(entry.rank)")
                                .font(.system(size: 68, weight: .black, design: .rounded))
                                .foregroundStyle(
                                    LinearGradient(
                                        colors: [activeTheme.accent, .white.opacity(0.22)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .padding(.bottom, 18)
                            posterNavItem(entry.item, section: entry.section, queue: queue)
                                .frame(width: 112)
                        }
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private func featuredPosterShelf(title: String, section: LibrarySection, items: [StreamItem]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.title3.bold())
                .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(items) { item in
                        posterNavItem(item, section: section, queue: items)
                            .frame(width: 116)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    @ViewBuilder
    private func posterNavItem(_ item: StreamItem, section: LibrarySection, queue: [StreamItem]) -> some View {
        switch section {
        case .live:
            Button {
                launchPlayback(section: .live, item: item, queue: queue, startOverride: nil)
            } label: {
                posterCard(item, isLive: true)
            }
            .buttonStyle(.plain)
        case .movies:
            if appSettings.showMovieDetailsScreen {
                NavigationLink(value: IOSMovieRoute(movie: item, queue: queue)) {
                    posterCard(item, isLive: false, section: .movies)
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    launchPlayback(section: .movies, item: item, queue: queue, startOverride: nil)
                } label: {
                    posterCard(item, isLive: false, section: .movies)
                }
                .buttonStyle(.plain)
            }
        case .series:
            NavigationLink(value: IOSSeriesRoute(series: item)) {
                posterCard(item, isLive: false, section: .series)
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private var iosFloatingDownloadPopup: some View {
        let activeJob = downloadManager.primaryActiveJob
        let completedTitle = downloadManager.lastCompletedTitle
        if let job = activeJob {
            Button {
                showingDownloadsSheet = true
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: job.state == .paused ? "pause.circle.fill" : "arrow.down.circle.fill")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(job.state == .paused ? .orange : activeTheme.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(job.displayTitle)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Spacer(minLength: 6)
                            Text(job.state == .paused ? t("Paused") : "\(Int(job.progress * 100))%")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(job.state == .paused ? .orange : activeTheme.accent)
                        }
                        ProgressView(value: job.progress)
                            .tint(job.state == .paused ? .orange : activeTheme.accent)
                        if !job.formattedTransferStats.isEmpty {
                            Text(job.formattedTransferStats)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.white.opacity(0.68))
                                .lineLimit(1)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(activeTheme.accent.opacity(0.45), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
            .padding(.bottom, 60)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if let completedTitle {
            Button {
                showingDownloadsSheet = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text("\(t("Downloaded")) · \(completedTitle)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.green.opacity(0.55), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
            }
            .buttonStyle(.plain)
            .padding(.bottom, 60)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func posterCard(_ item: StreamItem, isLive: Bool, section: LibrarySection = .movies) -> some View {
        let dlJob = isLive ? nil : downloadManager.activeJob(section: section, itemID: item.id)
        let isDL = !isLive && downloadManager.isDownloaded(section: section, itemID: item.id)
        let historyEntry = isLive ? nil : userStore.historyEntry(for: item.id, in: section)
        let historyProgress = historyEntry?.progress
        let isWatched = !isLive && (
            historyEntry?.isCompleted == true
            || historyEntry?.manuallyMarkedWatched == true
            || (section == .movies && userStore.tasteProfile.watchedItemIDs.contains("\(section.id)-\(item.id)"))
        )
        let cleanTitle = TopShelfEntry.cleanDisplayTitle(item.name)
        let ratingText = isLive ? nil : TopShelfEntry.formatRating(item.rating)?
            .replacingOccurrences(of: "/ 10", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let yearText = isLive ? nil : (item.releaseYear.map(String.init) ?? TopShelfEntry.inferReleaseYear(from: item.name).map(String.init))
        let metaLine = [yearText, ratingText].compactMap { $0 }.joined(separator: " · ")
        let is4K = !isLive && TopShelfEntry.inferQualityTags(from: item.name).contains("4K")
        let artURLs = store.bestArtworkURLs(for: item, in: isLive ? .live : section)
        let pageNavy = Color(red: 0.035, green: 0.045, blue: 0.075)

        if isLive {
            return AnyView(
                VStack(alignment: .leading, spacing: 5) {
                    IOSArtworkImage(
                        url: artURLs.first,
                        fallbackURLs: Array(artURLs.dropFirst()),
                        title: item.name,
                        aspectRatio: 16 / 10,
                        contentMode: .fit,
                        allowIMDbRescue: false
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Text(item.name)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            )
        }

        return AnyView(
            ZStack(alignment: .bottomLeading) {
                IOSArtworkImage(
                    url: artURLs.first,
                    fallbackURLs: Array(artURLs.dropFirst()),
                    title: item.name,
                    aspectRatio: 2 / 3,
                    contentMode: .fill,
                    allowIMDbRescue: true
                )

                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.44),
                        .init(color: pageNavy.opacity(0.68), location: 0.70),
                        .init(color: pageNavy.opacity(0.96), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(cleanTitle)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .shadow(color: .black.opacity(0.6), radius: 3, y: 1)
                    if !metaLine.isEmpty {
                        Text(metaLine)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.76))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, (historyProgress != nil || dlJob != nil) ? 10 : 8)

                if let dlJob {
                    GeometryReader { bar in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.18))
                            Rectangle()
                                .fill(dlJob.state == .paused ? Color.orange : activeTheme.accent)
                                .frame(width: max(4, bar.size.width * min(max(dlJob.progress, 0), 1)))
                        }
                    }
                    .frame(height: 3)
                } else if let prog = historyProgress, prog > 0.02, prog < WatchHistoryEntry.completionThreshold {
                    GeometryReader { bar in
                        ZStack(alignment: .leading) {
                            Rectangle().fill(Color.white.opacity(0.18))
                            Rectangle()
                                .fill(activeTheme.accent)
                                .frame(width: max(4, bar.size.width * prog))
                        }
                    }
                    .frame(height: 3)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
            )
            .overlay(alignment: .topLeading) {
                if let dlJob {
                    Text("\(Int(dlJob.progress * 100))%")
                        .font(.system(size: 9, weight: .heavy).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(pageNavy.opacity(0.80), in: Capsule())
                        .padding(6)
                } else if isWatched {
                    HStack(spacing: 3) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 9, weight: .bold))
                        Text(t("Watched"))
                            .font(.system(size: 9, weight: .heavy, design: .rounded))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(.black)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.green.opacity(0.92), in: Capsule())
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(6)
                } else if isDL {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.green)
                        .padding(4)
                        .background(pageNavy.opacity(0.76), in: Circle())
                        .padding(6)
                } else if is4K {
                    Text("4K")
                        .font(.system(size: 9, weight: .heavy, design: .rounded))
                        .foregroundStyle(.white.opacity(0.95))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(pageNavy.opacity(0.74), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8))
                        .padding(6)
                }
            }
        )
    }

    // MARK: - Section Tabs (Live / Movies / Series)

    private func sectionTab(
        _ section: LibrarySection,
        icon: String,
        searchText: Binding<String>,
        showHidden: Binding<Bool>
    ) -> some View {
        NavigationStack {
            sectionCategoriesView(section: section, searchText: searchText, showHidden: showHidden)
                .navigationDestination(for: IOSCategoryRoute.self) { route in
                    IOSCategoryItemsView(
                        section: route.section,
                        category: route.category,
                        allItems: store.items(in: route.section, categoryID: route.category.id),
                        defaultSortAlphabetically: appSettings.defaultSortAlphabetically,
                        showMovieDetailsScreen: appSettings.showMovieDetailsScreen,
                        userStore: userStore,
                        downloadManager: downloadManager,
                        store: store,
                        credentials: credentials,
                        lanSync: lanSync,
                        onPlayLive: { channel, queue in
                            launchPlayback(section: .live, item: channel, queue: queue, startOverride: nil)
                        },
                        onPlayMovieDirect: { movie, queue in
                            launchPlayback(section: .movies, item: movie, queue: queue, startOverride: nil)
                        }
                    )
                }
                .navigationDestination(for: IOSMovieRoute.self) { route in
                    IOSMovieDetailView(
                        movie: route.movie,
                        queue: route.queue,
                        store: store,
                        userStore: userStore,
                        downloadManager: downloadManager,
                        credentials: credentials,
                        appSettings: appSettings,
                        onPlay: { item, queue, override in
                            launchPlayback(section: .movies, item: item, queue: queue, startOverride: override)
                        },
                        onSelectPerson: { selectedInSightQuery = IOSInSightQuery(person: $0, excludingItemID: route.movie.id) },
                        onRequirePIN: requireParentalPIN
                    )
                }
                .navigationDestination(for: IOSSeriesRoute.self) { route in
                    IOSSeriesDetailView(
                        series: route.series,
                        store: store,
                        userStore: userStore,
                        downloadManager: downloadManager,
                        credentials: credentials,
                        appSettings: appSettings,
                        onPlayEpisode: { episode, season, queue, seasonMap, override in
                            launchPlayback(
                                section: .series,
                                item: episode,
                                parentSeries: route.series,
                                seasonNumber: season,
                                queue: queue,
                                startOverride: override,
                                episodeSeasonMap: seasonMap
                            )
                        },
                        onSelectPerson: { selectedInSightQuery = IOSInSightQuery(person: $0, excludingItemID: route.series.id) },
                        onRequirePIN: requireParentalPIN
                    )
                }
        }
        .tabItem { Label(section.localizedName(in: activeLanguage), systemImage: icon) }
    }

    private func sectionCategoriesView(
        section: LibrarySection,
        searchText: Binding<String>,
        showHidden: Binding<Bool>
    ) -> some View {
        let query = searchText.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let allCategories = store.categories[section] ?? []
        let rawVisibleCategories = HiddenCategories.visibleCategories(
            from: allCategories,
            in: section,
            hiddenKeys: userStore.hiddenCategoryKeys,
            includeHidden: showHidden.wrappedValue
        )
        let visibleCategories = rawVisibleCategories.sorted { lhs, rhs in
            let lPinned = userStore.isPinnedCategory(lhs.id, in: section)
            let rPinned = userStore.isPinnedCategory(rhs.id, in: section)
            if lPinned != rPinned { return lPinned }
            return false
        }
        let hiddenCount = allCategories.count - HiddenCategories.visibleCategories(
            from: allCategories,
            in: section,
            hiddenKeys: userStore.hiddenCategoryKeys,
            includeHidden: false
        ).count
        let previews = store.categoryPreviews[section] ?? [:]

        return Group {
            if !credentials.isComplete && !store.isDemoMode {
                emptyProviderPrompt
            } else if !query.isEmpty {
                IOSAsyncSearchResultsContainer(
                    query: query,
                    scope: .section(section),
                    store: store,
                    hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                    kidsMode: userStore.activeProfile.isKids
                ) { hits, broadcasts in
                    searchResultsList(hits, liveBroadcasts: broadcasts)
                }
            } else if visibleCategories.isEmpty && store.isLoading {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 12)], spacing: 12) {
                        ForEach(0..<8, id: \.self) { _ in
                            OzShimmerCard(cornerRadius: 14)
                                .frame(height: 112)
                        }
                    }
                    .padding()
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if section == .live {
                            // Live Tools & Inline Custom Channel Lists strip (keeps nav bar clean on iPhone)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    if store.isTVGuideEnabled(for: credentials) {
                                        liveToolChip(title: t("TV Guide"), icon: "calendar.day.timeline.left", tint: activeTheme.accent) {
                                            showingTVGuide = true
                                        }
                                    }
                                    liveToolChip(title: t("Custom Channel Lists"), icon: "list.star", tint: .orange) {
                                        showingCustomLists = true
                                    }
                                    ForEach(userStore.customChannelLists) { list in
                                        let listChannels = CustomChannelListManager.resolveItems(for: list, allLiveItems: store.items[.live] ?? [])
                                        Button {
                                            if let first = listChannels.first {
                                                launchPlayback(section: .live, item: first, queue: listChannels, startOverride: nil)
                                            } else {
                                                showingCustomLists = true
                                            }
                                        } label: {
                                            HStack(spacing: 5) {
                                                Image(systemName: "play.fill").font(.caption2)
                                                Text("\(list.name) (\(listChannels.count))")
                                                    .font(.caption.weight(.semibold))
                                            }
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 8)
                                            .background(Color.white.opacity(0.12), in: Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal)
                            }
                            .padding(.top, 6)
                        }

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 12)], spacing: 12) {
                            ForEach(visibleCategories) { cat in
                                let isHidden = userStore.isCategoryHidden(cat.id, in: section)
                                let isPinned = userStore.isPinnedCategory(cat.id, in: section)
                                NavigationLink(value: IOSCategoryRoute(section: section, category: cat)) {
                                    IOSCategoryCard(
                                        category: cat,
                                        section: section,
                                        summary: previews[cat.id],
                                        isHidden: isHidden
                                    )
                                    .overlay(alignment: .topLeading) {
                                        if isPinned {
                                            Image(systemName: "pin.fill")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(activeTheme.accent)
                                                .padding(6)
                                                .background(.black.opacity(0.65), in: Circle())
                                                .padding(6)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("ios.category.card.\(cat.id)")
                                .contextMenu {
                                    Button {
                                        userStore.togglePinnedCategory(cat.id, in: section)
                                    } label: {
                                        Label(isPinned ? t("Unpin Category") : t("Pin Category to Top"), systemImage: isPinned ? "pin.slash" : "pin")
                                    }
                                    Button {
                                        userStore.toggleCategoryHidden(cat.id, in: section)
                                    } label: {
                                        Label(isHidden ? t("Unhide Category") : t("Hide Category"), systemImage: isHidden ? "eye" : "eye.slash")
                                    }
                                }
                            }
                        }
                        .padding(.horizontal)
                        .padding(.bottom)
                    }
                }
                .refreshable {
                    guard credentials.isComplete else { return }
                    await Task {
                        await store.connect(
                            credentials: credentials,
                            forceRefresh: true,
                            refreshIntervalHours: appSettings.libraryRefreshHours
                        )
                    }.value
                }
            }
        }
        .background(Color(red: 0.04, green: 0.05, blue: 0.08).ignoresSafeArea())
        .navigationTitle(section.localizedName(in: activeLanguage))
        .searchable(text: searchText, prompt: section.localizedName(in: activeLanguage))
        .toolbar {
            if hiddenCount > 0 {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showHidden.wrappedValue.toggle()
                    } label: {
                        Image(systemName: showHidden.wrappedValue ? "eye.slash" : "eye")
                    }
                }
            }
        }
    }

    private func liveToolChip(title: String, icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(tint.opacity(0.16), in: Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(0.38), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Search Results & Favourites Sheet

    private func searchResultsList(
        _ results: [LibrarySearchResult],
        liveBroadcasts: [LiveBroadcastMatch]
    ) -> some View {
        let hasMultipleSections = Set(results.map(\.section)).count > 1
        let effectiveFilter: LibrarySection? = {
            guard hasMultipleSections,
                  let filter = searchSectionFilter,
                  results.contains(where: { $0.section == filter }) else { return nil }
            return filter
        }()
        let filtered: [LibrarySearchResult] = {
            guard let filter = effectiveFilter else { return results }
            return results.filter { $0.section == filter }
        }()

        return VStack(spacing: 0) {
            if hasMultipleSections {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        sectionFilterChip(title: "\(t("All")) (\(results.count))", isSelected: effectiveFilter == nil) {
                            searchSectionFilter = nil
                        }
                        ForEach(LibrarySection.allCases) { sec in
                            let count = results.filter { $0.section == sec }.count
                            if count > 0 {
                                sectionFilterChip(title: "\(sec.localizedName(in: activeLanguage)) (\(count))", isSelected: effectiveFilter == sec) {
                                    searchSectionFilter = sec
                                }
                            }
                        }
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                }
            }

            List {
                if !liveBroadcasts.isEmpty && (effectiveFilter == nil || effectiveFilter == .live) {
                    Section("Airing Live & Upcoming") {
                        ForEach(liveBroadcasts) { match in
                            let hasAlert = userStore.hasReminder(for: match.program.id)
                            HStack(spacing: 12) {
                                Button {
                                    if match.isAiringNow {
                                        launchPlayback(section: .live, item: match.channel, queue: liveBroadcasts.map(\.channel), startOverride: nil)
                                    } else {
                                        let url = resolvePlaybackURL(for: match.channel, section: .live)
                                        userStore.toggleReminder(for: match.program, channel: match.channel, streamURL: url)
                                    }
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(match.isAiringNow ? "LIVE" : match.program.start.formatted(date: .omitted, time: .shortened))
                                                .font(.caption2.weight(.heavy))
                                                .foregroundStyle(.black)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(match.isAiringNow ? Color.green : activeTheme.accent, in: Capsule())
                                            Text(match.channel.name)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                            if !match.isAiringNow && hasAlert {
                                                Image(systemName: "bell.fill")
                                                    .font(.caption2)
                                                    .foregroundStyle(.yellow)
                                            }
                                        }
                                        Text(match.program.title)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        if let sub = match.program.subtitle, !sub.isEmpty {
                                            Text(sub)
                                                .font(.caption)
                                                .foregroundStyle(activeTheme.accent)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)

                                Spacer()

                                if let vod = match.matchedVODMovie {
                                    Button {
                                        launchPlayback(section: .movies, item: vod, queue: [vod], startOverride: nil)
                                    } label: {
                                        Text("On-Demand")
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(.black)
                                            .padding(.horizontal, 9)
                                            .padding(.vertical, 5)
                                            .background(activeTheme.accent, in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                ForEach(filtered.prefix(150)) { result in
                    switch result.section {
                case .live:
                    Button {
                        launchPlayback(section: .live, item: result.item, queue: store.items[.live] ?? [result.item], startOverride: nil)
                    } label: {
                        searchRow(result)
                    }
                    .foregroundStyle(.primary)
                case .movies:
                    if appSettings.showMovieDetailsScreen {
                        NavigationLink(value: IOSMovieRoute(movie: result.item, queue: [result.item])) {
                            searchRow(result)
                        }
                    } else {
                        Button {
                            launchPlayback(section: .movies, item: result.item, queue: [result.item], startOverride: nil)
                        } label: {
                            searchRow(result)
                        }
                        .foregroundStyle(.primary)
                    }
                case .series:
                    NavigationLink(value: IOSSeriesRoute(series: result.item)) {
                        searchRow(result)
                    }
                    }
                }
            }
            .listStyle(.plain)
        }
    }

    private func sectionFilterChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isSelected ? .black : .white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(isSelected ? activeTheme.accent : Color.white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func searchRow(_ result: LibrarySearchResult) -> some View {
        let artURLs = store.bestArtworkURLs(for: result.item, in: result.section)
        return HStack(spacing: 12) {
            IOSArtworkImage(
                url: artURLs.first,
                fallbackURLs: Array(artURLs.dropFirst()),
                title: result.item.name,
                aspectRatio: result.section == .live ? 16 / 10 : 2 / 3,
                contentMode: result.section == .live ? .fit : .fill,
                allowIMDbRescue: result.section != .live
            )
            .frame(width: 44)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(result.item.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                Text(result.section.localizedName(in: activeLanguage))
                    .font(.caption)
                    .foregroundStyle(activeTheme.accent)
            }
        }
    }

    private var favouritesSheet: some View {
        let allFavs = userStore.favourites
        let effectiveFilter: LibrarySection? = {
            guard let filter = favouritesSectionFilter,
                  allFavs.contains(where: { $0.section == filter }) else { return nil }
            return filter
        }()
        let filteredFavs: [FavouriteEntry] = {
            guard let filter = effectiveFilter else { return allFavs }
            return allFavs.filter { $0.section == filter }
        }()
        return NavigationStack {
            VStack(spacing: 0) {
                if Set(allFavs.map(\.section)).count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            sectionFilterChip(title: "\(t("All")) (\(allFavs.count))", isSelected: effectiveFilter == nil) {
                                favouritesSectionFilter = nil
                            }
                            ForEach(LibrarySection.allCases) { sec in
                                let count = allFavs.filter { $0.section == sec }.count
                                if count > 0 {
                                    sectionFilterChip(title: "\(sec.localizedName(in: activeLanguage)) (\(count))", isSelected: effectiveFilter == sec) {
                                        favouritesSectionFilter = sec
                                    }
                                }
                            }
                        }
                        .padding(.horizontal)
                        .padding(.vertical, 8)
                    }
                }
                List {
                    ForEach(Array(filteredFavs.enumerated()), id: \.element.id) { idx, fav in
                        let available = store.isSavedItemAvailable(fav.item, in: fav.section, downloads: downloadManager)
                        HStack(spacing: 12) {
                            Button {
                                pendingSavedPlayback = {
                                    if fav.section == .live {
                                        launchPlayback(section: .live, item: fav.item, queue: store.items[.live] ?? [fav.item], startOverride: nil)
                                    } else if fav.section == .movies {
                                        playSavedMovie(fav.item, startOverride: nil)
                                    } else if let saved = userStore.historyEntry(for: fav.item.id, in: .series), let ep = saved.episode {
                                        launchPlayback(section: .series, item: ep, parentSeries: fav.item, seasonNumber: saved.seasonNumber, queue: [ep], startOverride: nil, hasFullSeriesQueue: false)
                                    } else {
                                        selectedTab = .series
                                        seriesSearchText = fav.item.name
                                    }
                                }
                                showingFavouritesSheet = false
                            } label: {
                                HStack(spacing: 12) {
                                    let favArt = store.bestArtworkURLs(for: fav.item, in: fav.section)
                                    IOSArtworkImage(
                                        url: favArt.first,
                                        fallbackURLs: Array(favArt.dropFirst()),
                                        title: fav.item.name,
                                        aspectRatio: fav.section == .live ? 16 / 10 : 2 / 3,
                                        contentMode: fav.section == .live ? .fit : .fill,
                                        allowIMDbRescue: fav.section != .live
                                    )
                                        .frame(width: 46)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(fav.item.name).font(.subheadline.weight(.semibold))
                                        Text(available ? fav.section.localizedName(in: activeLanguage) : t("Unavailable"))
                                            .font(.caption)
                                            .foregroundStyle(activeTheme.accent)
                                    }
                                }
                            }
                            .foregroundStyle(.primary)
                            .disabled(!available)
                            Spacer()
                            if effectiveFilter == nil {
                                if idx > 0 {
                                    Button {
                                        userStore.moveFavourite(from: idx, to: idx - 1)
                                    } label: {
                                        Image(systemName: "arrow.up").font(.caption)
                                    }
                                    .buttonStyle(.borderless)
                                }
                                if idx < allFavs.count - 1 {
                                    Button {
                                        userStore.moveFavourite(from: idx, to: idx + 1)
                                    } label: {
                                        Image(systemName: "arrow.down").font(.caption)
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                userStore.toggleFavourite(fav.item, in: fav.section, playbackURLProvider: resolvePlaybackURL)
                            } label: {
                                Label(t("Remove"), systemImage: "heart.slash")
                            }
                        }
                    }
                }
            }
            .navigationTitle(t("My List"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(t("Done")) { showingFavouritesSheet = false }
                }
            }
        }
    }

    private var watchHistorySheet: some View {
        let relativeFormatter: RelativeDateTimeFormatter = {
            let f = RelativeDateTimeFormatter()
            f.locale = Locale(identifier: activeLanguage.localeIdentifier)
            f.unitsStyle = .short
            return f
        }()
        return NavigationStack {
            Group {
                if userStore.watchHistory.isEmpty {
                    ContentUnavailableView(
                        t("No Watch History"),
                        systemImage: "clock.arrow.circlepath",
                        description: Text(t("Movies and Series you watch will appear here so you can resume or clear them anytime."))
                    )
                } else {
                    List {
                        ForEach(userStore.watchHistory) { entry in
                            let available = canResumeSavedItem(entry)
                            Button {
                                pendingSavedPlayback = { playHistoryEntry(entry, startFromBeginning: entry.isCompleted) }
                                showingWatchHistorySheet = false
                            } label: {
                                HStack(spacing: 12) {
                                    let artURLs = store.bestArtworkURLs(for: entry.item, in: entry.section)
                                    IOSArtworkImage(
                                        url: artURLs.first,
                                        fallbackURLs: Array(artURLs.dropFirst()),
                                        title: entry.item.name,
                                        aspectRatio: 2 / 3
                                    )
                                    .frame(width: 48, height: 70)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(TopShelfEntry.cleanDisplayTitle(entry.item.name))
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)

                                        Text(available ? entry.subtitle : t("Unavailable"))
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(entry.isCompleted ? .green : activeTheme.accent)
                                            .lineLimit(1)

                                        if let prog = entry.progress, prog > 0.02, !entry.isCompleted {
                                            ProgressView(value: prog)
                                                .tint(activeTheme.accent)
                                        }

                                        Text(relativeFormatter.localizedString(for: entry.watchedAt, relativeTo: .now))
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                                .padding(.vertical, 2)
                            }
                            .disabled(!available)
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    userStore.removeFromHistory(entry, playbackURLProvider: resolvePlaybackURL)
                                } label: {
                                    Label(t("Remove"), systemImage: "trash")
                                }
                            }
                            .contextMenu {
                                Button {
                                    pendingSavedPlayback = { playHistoryEntry(entry, startFromBeginning: true) }
                                    showingWatchHistorySheet = false
                                } label: {
                                    Label(t("Play from Beginning"), systemImage: "arrow.counterclockwise")
                                }
                                .disabled(!available)
                                Button(role: .destructive) {
                                    userStore.removeFromHistory(entry, playbackURLProvider: resolvePlaybackURL)
                                } label: {
                                    Label(t("Remove from History"), systemImage: "trash")
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle(t("Watch History"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !userStore.watchHistory.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(t("Clear All"), role: .destructive) {
                            confirmClearHistory = true
                        }
                        .foregroundStyle(.red)
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(t("Done")) { showingWatchHistorySheet = false }
                }
            }
            .confirmationDialog(
                t("Clear Watch History?"),
                isPresented: $confirmClearHistory,
                titleVisibility: .visible
            ) {
                Button(t("Clear All"), role: .destructive) {
                    userStore.clearHistory(playbackURLProvider: resolvePlaybackURL)
                }
                Button(t("Cancel"), role: .cancel) {}
            } message: {
                Text(t("This removes all saved movies and series progress from your watch history."))
            }
        }
    }

    // MARK: - Helpers

    private func canResumeSavedItem(_ entry: WatchHistoryEntry) -> Bool {
        store.isSavedItemAvailable(entry.item, in: entry.section, downloads: downloadManager, playableItem: entry.playableItem)
    }

    private func resolvePlaybackURL(for item: StreamItem, section: LibrarySection) -> URL? {
        if let local = downloadManager.localMediaURL(section: section, itemID: item.id) {
            return local
        }
        // Defense-in-depth: never send a stale/old-provider link to the player.
        // Always resolve from the MATCHED live catalog item, never from a stale saved StreamItem.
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
            guard let parent = activePlayback?.parentSeries,
                  store.containsCatalogItem(parent, in: .series) else {
                return nil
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
        return store.playbackURL(
            for: matched,
            section: section,
            server: credentials.server,
            username: credentials.username,
            password: credentials.password
        )
    }

    private func activateDemoMode() {
        providerSwitchTask?.cancel()
        userStore.isSwitchingProvider = false
        let oldScope = userStore.activeProviderScopeKey
        activePlayback = nil
        quickDetailSelection = nil
        selectedSmartHub = nil
        selectedInSightQuery = nil
        store.loadDemoCatalog()
        if oldScope != ProviderScopeKey.demo {
            userStore.switchProvider(
                toScopeKey: ProviderScopeKey.demo,
                providerName: "Demo Streams",
                newCatalog: store.items,
                downloadManager: downloadManager,
                iptvStore: store,
                credentials: credentials,
                settings: appSettings,
                showNotice: !oldScope.isEmpty,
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
        }
        if isRemovingActive {
            providerSwitchTask?.cancel()
            userStore.isSwitchingProvider = false
            activePlayback = nil
            quickDetailSelection = nil
            selectedSmartHub = nil
            selectedInSightQuery = nil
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

    private func playDownloadedEntry(_ entry: DownloadedMediaItem) {
        if entry.section == .series {
            let siblingEntries = downloadManager.downloads
                .filter { $0.section == .series && $0.parentSeries?.id == entry.parentSeries?.id }
            let siblings = siblingEntries.map(\.item)
            var seasonMap: [String: String] = [:]
            for dl in siblingEntries {
                if let s = dl.seasonNumber { seasonMap[dl.item.id] = s }
            }
            if let s = entry.seasonNumber { seasonMap[entry.item.id] = s }
            launchPlayback(
                section: .series,
                item: entry.item,
                parentSeries: entry.parentSeries,
                seasonNumber: entry.seasonNumber,
                queue: siblings.isEmpty ? [entry.item] : siblings,
                startOverride: nil,
                hasFullSeriesQueue: false,
                episodeSeasonMap: seasonMap
            )
        } else {
            playSavedMovie(entry.item, startOverride: nil)
        }
    }

    private func playPendingSavedItem() {
        let action = pendingSavedPlayback
        pendingSavedPlayback = nil
        action?()
    }

    @discardableResult
    private func saveProviderCredentials(
        _ updated: ProviderCredentials,
        syncWithICloud shouldSync: Bool,
        showSwitchNotice: Bool = true,
        management: SavedProviderRequest? = nil
    ) -> Task<SavedProviderIssue?, Never>? {
        let clean = updated.normalized
        guard clean.isComplete else { return Task { .connection } }
        if management == nil && SavedProvidersStore.isRemoved(clean, includeICloud: shouldSync) { return nil }
        if let management, !management.appliesToSelection(credentials) {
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

        // Same provider edit (e.g. password/EPG offset): update in place without resetting user lists.
        if isSameSelection && management == nil {
            credentials = clean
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
                userStore.reconcileActiveCatalog(store: store, credentials: credentials)
            }
            return nil
        }

        // Transactional provider switch: verify new provider catalog BEFORE mutating active credentials or user data.
        providerSwitchTask?.cancel()
        userStore.isSwitchingProvider = true
        userStore.providerSwitchError = nil
        let targetName = management?.name ?? SavedProvidersStore.load(includeICloud: shouldSync)
            .first(where: { SavedProviderProfile.profileID(for: $0.credentials) == SavedProviderProfile.profileID(for: clean) })?.name
            ?? SavedProviderProfile.defaultName(for: clean)

        providerSwitchTask = Task {
            do {
                let staged = try await store.stageConnect(
                    credentials: clean,
                    forceRefresh: true,
                    refreshIntervalHours: appSettings.libraryRefreshHours,
                    lowDataActive: isLowDataActive
                )
                try Task.checkCancellation()
                if let management {
                    if case .save(let draft) = management, staged.fromCache,
                       draft.original?.credentials.normalized != clean {
                        throw SavedProviderIssue.connection
                    }
                    try SavedProvidersStore.commit(management, syncToICloud: shouldSync, updateSelection: true)
                } else {
                    if SavedProvidersStore.isRemoved(clean, includeICloud: shouldSync) {
                        userStore.isSwitchingProvider = false
                        return nil
                    }
                    guard ProviderCredentialsStore.save(clean, syncWithICloud: shouldSync) else { throw SavedProviderIssue.storage }
                    SavedProvidersStore.upsert(credentials: clean, syncToICloud: shouldSync)
                }
                credentials = clean
                syncWithICloud = shouldSync
                if !isSameSelection {
                    activePlayback = nil
                    quickDetailSelection = nil
                    selectedSmartHub = nil
                    selectedInSightQuery = nil
                }
                let strippedEPG = store.commitStagedCatalog(staged, credentials: credentials, lowDataActive: isLowDataActive)
                if isSameSelection {
                    userStore.reconcileActiveCatalog(store: store, credentials: credentials)
                } else {
                    userStore.switchProvider(
                        toScopeKey: newScopeKey,
                        providerName: targetName,
                        newCatalog: store.items,
                        strippedDirectEPGCount: strippedEPG,
                        downloadManager: downloadManager,
                        iptvStore: store,
                        credentials: credentials,
                        settings: appSettings,
                        showNotice: showSwitchNotice && !oldScopeKey.isEmpty,
                        playbackURLProvider: resolvePlaybackURL
                    )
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

    private func refreshLANShareState() {
        guard scenePhase == .active else { return }
        lanSync.syncAccountKey = OzSyncAccountKey.make(from: credentials)
        lanSync.syncExchangeHandler = { sealed in
            guard userStore.holdsData(for: credentials),
                  let incoming = OzSyncSeal.open(sealed, for: credentials) else { return nil }
            var mutableSettings = appSettings
            let local = userStore.exportSyncBundle(credentials: credentials, appSettings: mutableSettings)
            let outcome = OzSyncMerger.merge(local: local, remote: incoming)
            if outcome.didChangeLocal {
                userStore.applyMergedSyncBundle(outcome.merged, currentSettings: &mutableSettings, iptvStore: store)
                appSettings = mutableSettings
                let effective = userStore.effectiveSettingsForProfile(mutableSettings)
                userStore.refreshRecommendations(store: store, settings: effective)
            }
            return OzSyncSeal.seal(outcome.merged, for: credentials).map { (reply: $0, peerName: incoming.deviceName) }
        }
        lanSync.startCompanionHost()
        if syncWithICloud && credentials.isComplete {
            lanSync.startSharing(credentials: credentials)
        } else {
            lanSync.stopSharing()
        }
    }

    private func triggerDeviceSyncNow() async {
        await lanSync.syncNow(
            credentials: credentials,
            userStore: userStore,
            store: store,
            appSettings: appSettings,
            onSettingsUpdated: { updated in
                appSettings = updated
            }
        )
    }

    private func triggerDeviceSyncIfDue(maxCooldownSeconds: TimeInterval? = nil) async {
        await lanSync.syncIfDue(
            credentials: credentials,
            userStore: userStore,
            store: store,
            appSettings: appSettings,
            maxCooldownSeconds: maxCooldownSeconds,
            onSettingsUpdated: { updated in
                appSettings = updated
            }
        )
    }

    private func launchPlayback(
        section: LibrarySection,
        item: StreamItem,
        parentSeries: StreamItem? = nil,
        seasonNumber: String? = nil,
        queue: [StreamItem],
        startOverride: Double?,
        hasFullSeriesQueue: Bool = true,
        episodeSeasonMap: [String: String] = [:]
    ) {
        activePlayback = IOSPlaybackSession(
            section: section,
            item: item,
            parentSeries: parentSeries,
            seasonNumber: seasonNumber,
            queue: queue.isEmpty ? [item] : queue,
            hasFullSeriesQueue: section != .series || (hasFullSeriesQueue && !queue.isEmpty),
            episodeSeasonMap: episodeSeasonMap,
            startSecondsOverride: startOverride,
            originProviderScopeKey: userStore.activeProviderScopeKey
        )
    }

    private func playHistoryEntry(_ entry: WatchHistoryEntry, startFromBeginning: Bool) {
        let override: Double? = startFromBeginning ? 0 : nil
        switch entry.section {
        case .live:
            launchPlayback(section: .live, item: entry.item, queue: store.items[.live] ?? [entry.item], startOverride: nil)
        case .movies:
            playSavedMovie(entry.item, startOverride: override)
        case .series:
            launchPlayback(
                section: .series,
                item: entry.playableItem,
                parentSeries: entry.item,
                seasonNumber: entry.seasonNumber,
                queue: [entry.playableItem],
                startOverride: override,
                hasFullSeriesQueue: false
            )
        }
    }

    private func playSavedMovie(_ item: StreamItem, startOverride: Double?) {
        let play = { launchPlayback(section: .movies, item: item, queue: [item], startOverride: startOverride) }
        let maxRating = userStore.effectiveMaxMovieRating(settings: appSettings)
        if maxRating != "all" {
            let itemID = store.catalogItem(matching: item, in: .movies)?.id ?? item.id
            let rating = store.mediaInfoCache["\(LibrarySection.movies.id)-\(itemID)"]?.parentsGuide?.ageRating
            if ParentalRatingGuard.severityRank(for: rating) == nil
                || ParentalRatingGuard.isRestricted(ageRating: rating, maxAllowed: maxRating) {
                requireParentalPIN(play)
                return
            }
        }
        play()
    }

    private func requireParentalPIN(_ action: @escaping () -> Void) {
        if appSettings.hasParentalPIN {
            pendingUnlockedAction = action
            pinMode = .unlock
        } else if userStore.activeProfile.isKids {
            // In Kids Mode without a PIN, open Profiles so an adult can switch profiles instead of bypassing restriction
            showingProfilesSheet = true
        } else {
            action()
        }
    }
}

// MARK: - Category Items Screen (Channels list or 3-column Poster Grid)

private struct IOSCategoryItemsView: View {
    @Environment(\.appLanguage) private var lang
    @Environment(\.ozTheme) private var theme

    let section: LibrarySection
    let category: ProviderCategory
    let allItems: [StreamItem]
    let defaultSortAlphabetically: Bool
    let showMovieDetailsScreen: Bool
    let userStore: UserLibraryStore
    let downloadManager: DownloadManager
    let store: IPTVStore
    let credentials: ProviderCredentials
    let lanSync: NearbyProviderSync
    let onPlayLive: (StreamItem, [StreamItem]) -> Void
    let onPlayMovieDirect: (StreamItem, [StreamItem]) -> Void

    @State private var sortOrder: CategorySortOrder
    @State private var filterText = ""
    @State private var epgByChannelID: [String: EPGNowNext] = [:]
    @State private var overridingChannel: StreamItem?
    @State private var visibleLiveCount = 120

    init(
        section: LibrarySection,
        category: ProviderCategory,
        allItems: [StreamItem],
        defaultSortAlphabetically: Bool,
        showMovieDetailsScreen: Bool,
        userStore: UserLibraryStore,
        downloadManager: DownloadManager,
        store: IPTVStore,
        credentials: ProviderCredentials,
        lanSync: NearbyProviderSync,
        onPlayLive: @escaping (StreamItem, [StreamItem]) -> Void,
        onPlayMovieDirect: @escaping (StreamItem, [StreamItem]) -> Void
    ) {
        self.section = section
        self.category = category
        self.allItems = allItems
        self.defaultSortAlphabetically = defaultSortAlphabetically
        self.showMovieDetailsScreen = showMovieDetailsScreen
        self.userStore = userStore
        self.downloadManager = downloadManager
        self.store = store
        self.credentials = credentials
        self.lanSync = lanSync
        self.onPlayLive = onPlayLive
        self.onPlayMovieDirect = onPlayMovieDirect
        _sortOrder = State(initialValue: (section != .live && defaultSortAlphabetically) ? .alphabetical : .provider)
    }

    private func sendToConnectedTV(_ item: StreamItem, queueNext: Bool) {
        guard let peer = lanSync.companionTVPeers.first,
              let url = store.playbackURL(for: item, section: section, server: credentials.server, username: credentials.username, password: credentials.password) else {
            return
        }
        let payload = HandoffPlaybackPayload(
            item: item,
            section: section,
            playbackURLString: url.absoluteString,
            positionSeconds: 0,
            senderName: UIDevice.current.name,
            seriesTitle: nil,
            seasonNumber: nil,
            episodeNumber: item.episodeNumber,
            sentAt: .now
        )
        let cmd = CompanionCommand(action: queueNext ? .queueNext : .playItem, seconds: nil, payload: payload, senderName: UIDevice.current.name)
        lanSync.sendCompanionCommand(cmd, to: peer)
    }

    private func t(_ key: String) -> String { L10n.t(key, language: lang) }

    private var displayedItems: [StreamItem] {
        let base: [StreamItem]
        if section == .live {
            base = allItems
        } else {
            let stacked = store.stackedGroups(in: section, categoryID: category.id)
            base = store.filteredUnwatchedGroups(stacked, in: section, tasteProfile: userStore.tasteProfile)
        }
        let query = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = query.isEmpty ? base : base.filter { $0.name.localizedStandardContains(query) }
        guard section != .live else { return filtered }
        return sortOrder.sort(filtered)
    }

    var body: some View {
        let guideEnabled = store.isTVGuideEnabled(for: credentials)
        Group {
            if section == .live {
                let liveItems = displayedItems
                let visibleLive = Array(liveItems.prefix(visibleLiveCount))
                List {
                    ForEach(visibleLive) { channel in
                        let isFav = userStore.isFavourite(channel, in: .live)
                        let nowNext: EPGNowNext? = guideEnabled
                            ? (epgByChannelID[channel.id].flatMap { $0.current != nil ? $0 : nil }
                                ?? store.xmltvPrograms(for: channel).map { EPGNowNext.resolve(from: $0, at: .now) })
                            : nil
                        Button {
                            onPlayLive(channel, liveItems)
                        } label: {
                            HStack(spacing: 12) {
                                IOSArtworkImage(url: channel.artwork, title: channel.name, aspectRatio: 16 / 10, contentMode: .fit)
                                    .frame(width: 64)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Text(channel.name)
                                            .font(.body.weight(.medium))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        if channel.supportsCatchUp {
                                            Image(systemName: "clock.arrow.circlepath")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(theme.accent)
                                        }
                                    }
                                    if let current = nowNext?.current {
                                        Text(current.title)
                                            .font(.caption)
                                            .foregroundStyle(.white.opacity(0.72))
                                            .lineLimit(1)
                                        if let progress = current.progress(at: .now) {
                                            GeometryReader { bar in
                                                ZStack(alignment: .leading) {
                                                    Capsule().fill(.white.opacity(0.16))
                                                    Capsule()
                                                        .fill(theme.accent)
                                                        .frame(width: max(6, bar.size.width * progress))
                                                }
                                            }
                                            .frame(height: 3.5)
                                        }
                                    }
                                }
                                Spacer()
                                if isFav {
                                    Image(systemName: "heart.fill").foregroundStyle(.pink).font(.caption)
                                }
                                Image(systemName: "play.circle.fill")
                                    .font(.title3)
                                    .foregroundStyle(theme.accent)
                            }
                            .padding(.vertical, 3)
                        }
                        .accessibilityIdentifier("ios.live.card.\(channel.id)")
                        .task(id: "\(channel.id)-\(guideEnabled)") {
                            guard guideEnabled, epgByChannelID[channel.id] == nil else { return }
                            let programs = await store.fetchFullEPG(for: channel, credentials: credentials)
                            if !programs.isEmpty {
                                epgByChannelID[channel.id] = EPGNowNext.resolve(from: programs)
                            }
                        }
                        .listRowBackground(Color(red: 0.06, green: 0.08, blue: 0.13))
                        .contextMenu {
                            if guideEnabled {
                                Button {
                                    overridingChannel = channel
                                } label: {
                                    Label("Match EPG Channel…", systemImage: "wand.and.stars")
                                }
                            }
                        }
                        .swipeActions {
                            if let tvPeer = lanSync.companionTVPeers.first {
                                Button {
                                    sendToConnectedTV(channel, queueNext: false)
                                } label: {
                                    Label(tvPeer.name, systemImage: "appletv.fill")
                                }
                                .tint(theme.accent)
                            }
                            Button {
                                userStore.toggleFavourite(channel, in: .live, playbackURLProvider: { item, sec in
                                    store.playbackURL(for: item, section: sec, server: credentials.server, username: credentials.username, password: credentials.password)
                                })
                            } label: {
                                Label(isFav ? t("Unfavourite") : t("Favourite"), systemImage: isFav ? "heart.slash" : "heart")
                            }
                            .tint(.pink)
                        }
                    }

                    if visibleLive.count < liveItems.count {
                        Button {
                            visibleLiveCount = min(liveItems.count, visibleLiveCount + 120)
                        } label: {
                            Label(
                                L10n.format("Show more channels ({1} of {2})", visibleLive.count.formatted(), liveItems.count.formatted(), language: lang),
                                systemImage: "plus.circle"
                            )
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                        }
                        .listRowBackground(Color(red: 0.06, green: 0.08, blue: 0.13))
                    }
                }
                .listStyle(.plain)
                .sheet(item: $overridingChannel) { target in
                    EPGChannelOverrideSheet(
                        channel: target,
                        store: store,
                        onApplied: {
                            if let matched = store.xmltvPrograms(for: target) {
                                epgByChannelID[target.id] = EPGNowNext.resolve(from: matched, at: .now)
                            } else {
                                epgByChannelID.removeValue(forKey: target.id)
                            }
                        }
                    )
                    .environment(\.appLanguage, lang)
                    .environment(\.ozTheme, theme)
                }
            } else {
                let items = displayedItems
                let alphaIndex = (sortOrder == .alphabetical && items.count > 24)
                    ? CategorySortOrder.alphabetIndex(for: items)
                    : []
                ScrollViewReader { proxy in
                    VStack(spacing: 0) {
                        if !alphaIndex.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(alphaIndex, id: \.letter) { entry in
                                        Button(entry.letter) {
                                            withAnimation(.easeInOut(duration: 0.2)) {
                                                proxy.scrollTo(entry.firstItemID, anchor: .top)
                                            }
                                        }
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.white)
                                        .frame(width: 28, height: 26)
                                        .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                            }
                        }

                        ScrollView {
                            LazyVGrid(
                                columns: [GridItem(.adaptive(minimum: 112), spacing: 10)],
                                spacing: 14
                            ) {
                                ForEach(items) { item in
                                    let isFav = userStore.isFavourite(item, in: section)
                                    Group {
                                        if section == .movies {
                                            if showMovieDetailsScreen {
                                                NavigationLink(value: IOSMovieRoute(movie: item, queue: items)) {
                                                    gridPoster(item, isFav: isFav)
                                                }
                                                .buttonStyle(.plain)
                                                .accessibilityIdentifier("ios.movie.card.\(item.id)")
                                            } else {
                                                Button { onPlayMovieDirect(item, items) } label: {
                                                    gridPoster(item, isFav: isFav)
                                                }
                                                .buttonStyle(.plain)
                                                .accessibilityIdentifier("ios.movie.card.\(item.id)")
                                            }
                                        } else {
                                            NavigationLink(value: IOSSeriesRoute(series: item)) {
                                                gridPoster(item, isFav: isFav)
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityIdentifier("ios.series.card.\(item.id)")
                                        }
                                    }
                                    .id(item.id)
                                    .contextMenu {
                                        if let tvPeer = lanSync.companionTVPeers.first, section == .movies {
                                            Button {
                                                sendToConnectedTV(item, queueNext: false)
                                            } label: {
                                                Label("Play on \(tvPeer.name)", systemImage: "appletv.fill")
                                            }
                                            Button {
                                                sendToConnectedTV(item, queueNext: true)
                                            } label: {
                                                Label("Queue Next on \(tvPeer.name)", systemImage: "text.badge.plus")
                                            }
                                        }
                                        Button {
                                            userStore.toggleFavourite(item, in: section, playbackURLProvider: { target, sec in
                                                store.playbackURL(for: target, section: sec, server: credentials.server, username: credentials.username, password: credentials.password)
                                            })
                                        } label: {
                                            Label(isFav ? t("Remove from My List") : t("Add to My List"), systemImage: isFav ? "bookmark.slash" : "bookmark")
                                        }
                                        Button {
                                            userStore.markAlreadyWatched(item, in: section, store: store, playbackURLProvider: { target, sec in
                                                store.playbackURL(for: target, section: sec, server: credentials.server, username: credentials.username, password: credentials.password)
                                            })
                                        } label: {
                                            Label(t("Already Watched"), systemImage: "checkmark.circle")
                                        }
                                        Button(role: .destructive) {
                                            userStore.dismissRecommendation(item, in: section, store: store)
                                        } label: {
                                            Label(t("Not Interested"), systemImage: "hand.thumbsdown")
                                        }
                                    }
                                }
                            }
                            .padding(12)
                        }
                    }
                }
            }
        }
        .background(Color(red: 0.04, green: 0.05, blue: 0.08).ignoresSafeArea())
        .navigationTitle(category.name)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $filterText, prompt: category.name)
        .toolbar {
            if section != .live {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        ForEach(CategorySortOrder.allCases) { option in
                            Button {
                                sortOrder = option
                            } label: {
                                Label(
                                    t(option.rawValue),
                                    systemImage: sortOrder == option ? "checkmark" : option.icon
                                )
                            }
                        }
                    } label: {
                        Image(systemName: sortOrder.icon)
                    }
                    .accessibilityLabel(t(sortOrder.rawValue))
                }
            }
        }
    }

    private func gridPoster(_ item: StreamItem, isFav: Bool) -> some View {
        let dlJob = downloadManager.activeJob(section: section, itemID: item.id)
        let isDL = downloadManager.isDownloaded(section: section, itemID: item.id)
        let historyEntry = userStore.historyEntry(for: item.id, in: section)
        let historyProgress = historyEntry?.progress
        let isWatched = historyEntry?.isCompleted == true
            || historyEntry?.manuallyMarkedWatched == true
            || (section == .movies && userStore.tasteProfile.watchedItemIDs.contains("\(section.id)-\(item.id)"))
        let cleanTitle = TopShelfEntry.cleanDisplayTitle(item.name)
        let ratingText = TopShelfEntry.formatRating(item.rating)?
            .replacingOccurrences(of: "/ 10", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let yearText = item.releaseYear.map(String.init) ?? TopShelfEntry.inferReleaseYear(from: item.name).map(String.init)
        let metaLine = [yearText, ratingText].compactMap { $0 }.joined(separator: " · ")
        let is4K = TopShelfEntry.inferQualityTags(from: item.name).contains("4K")
        let artURLs = store.bestArtworkURLs(for: item, in: section)
        let pageNavy = Color(red: 0.035, green: 0.045, blue: 0.075)

        return ZStack(alignment: .bottomLeading) {
            IOSArtworkImage(
                url: artURLs.first,
                fallbackURLs: Array(artURLs.dropFirst()),
                title: item.name,
                aspectRatio: 2 / 3,
                contentMode: .fill,
                allowIMDbRescue: true
            )

            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.44),
                    .init(color: pageNavy.opacity(0.68), location: 0.70),
                    .init(color: pageNavy.opacity(0.96), location: 1.0)
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 2) {
                Text(cleanTitle)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .shadow(color: .black.opacity(0.6), radius: 3, y: 1)
                if !metaLine.isEmpty {
                    Text(metaLine)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.76))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, (historyProgress != nil || dlJob != nil) ? 10 : 8)

            if let dlJob {
                GeometryReader { bar in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color.white.opacity(0.18))
                        Rectangle()
                            .fill(dlJob.state == .paused ? Color.orange : theme.accent)
                            .frame(width: max(4, bar.size.width * min(max(dlJob.progress, 0), 1)))
                    }
                }
                .frame(height: 3)
            } else if let prog = historyProgress, prog > 0.02, prog < WatchHistoryEntry.completionThreshold {
                GeometryReader { bar in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color.white.opacity(0.18))
                        Rectangle()
                            .fill(theme.accent)
                            .frame(width: max(4, bar.size.width * prog))
                    }
                }
                .frame(height: 3)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.09), lineWidth: 1)
        )
        .overlay(alignment: .topLeading) {
            if let dlJob {
                Text("\(Int(dlJob.progress * 100))%")
                    .font(.system(size: 9, weight: .heavy).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(pageNavy.opacity(0.80), in: Capsule())
                    .padding(6)
            } else if isWatched {
                HStack(spacing: 3) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 9, weight: .bold))
                    Text(t("Watched"))
                        .font(.system(size: 9, weight: .heavy, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }
                .foregroundStyle(.black)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.green.opacity(0.92), in: Capsule())
                .fixedSize(horizontal: false, vertical: true)
                .padding(6)
            } else if isDL {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.green)
                    .padding(4)
                    .background(pageNavy.opacity(0.76), in: Circle())
                    .padding(6)
            } else if is4K {
                Text("4K")
                    .font(.system(size: 9, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white.opacity(0.95))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(pageNavy.opacity(0.74), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.white.opacity(0.22), lineWidth: 0.8))
                    .padding(6)
            }
        }
        .overlay(alignment: .topTrailing) {
            if isFav {
                Image(systemName: "heart.fill")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.pink)
                    .padding(5)
                    .background(pageNavy.opacity(0.72), in: Circle())
                    .padding(6)
            }
        }
    }
}

