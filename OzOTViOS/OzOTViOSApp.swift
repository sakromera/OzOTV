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
        guard !channelName.isEmpty || !channelID.isEmpty else { return }
        await MainActor.run {
            NotificationCenter.default.post(
                name: OzOTVLaunchNotification.playChannelName,
                object: nil,
                userInfo: ["channelName": channelName, "channelID": channelID]
            )
        }
    }
}

@main
struct OzOTViOSApp: App {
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

private struct IOSMovieRoute: Hashable {
    let movie: StreamItem
    let queue: [StreamItem]
}

private struct IOSSeriesRoute: Hashable {
    let series: StreamItem
}

@MainActor
private struct IOSRootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var credentials = ProviderCredentialsStore.load()
    @State private var syncWithICloud = ProviderCredentialsStore.isICloudSyncEnabled()
    @State private var appSettings = AppSettingsStore.load()
    @State private var networkMonitor = NetworkConstrainedMonitor()
    @State private var store = IPTVStore()
    @State private var userStore = UserLibraryStore()
    @State private var downloadManager = DownloadManager()
    @State private var lanSync = NearbyProviderSync()

    @State private var selectedTab: IOSTab = .home
    @State private var didApplyStartTab = false
    @State private var showingProviderSheet = false
    @State private var showingFavouritesSheet = false
    @State private var showingDownloadsSheet = false
    @State private var showingTasteOnboarding = false
    @State private var showingTVGuide = false
    @State private var showingMultiView = false
    @State private var showingCustomLists = false
    @State private var showingProfilesSheet = false
    @State private var activePlayback: IOSPlaybackSession?
    @State private var pinMode: IOSPINPromptSheet.Mode?
    @State private var pendingUnlockedAction: (() -> Void)?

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
        OzAccentTheme(rawValue: appSettings.accentTheme) ?? .cyan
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
                    Section("Browse") {
                        sidebarRow(.home, title: t("Home"), icon: "house.fill")
                        sidebarRow(.live, title: t("Live TV"), icon: "dot.radiowaves.left.and.right")
                        sidebarRow(.movies, title: t("Movies"), icon: "film.fill")
                        sidebarRow(.series, title: t("Series"), icon: "tv.fill")
                    }
                    Section("Live Tools") {
                        Button { showingTVGuide = true } label: {
                            Label(t("TV Guide"), systemImage: "calendar.day.timeline.left")
                        }
                        Button { showingMultiView = true } label: {
                            Label(t("Multi-View"), systemImage: "rectangle.split.2x2")
                        }
                        Button { showingCustomLists = true } label: {
                            Label(t("Custom Channel Lists"), systemImage: "list.star")
                        }
                    }
                    Section("Library") {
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
                        onPlayEpisode: { episode, season, queue, override in
                            launchPlayback(
                                section: .series,
                                item: episode,
                                parentSeries: route.series,
                                seasonNumber: season,
                                queue: queue,
                                startOverride: override
                            )
                        },
                        onRequirePIN: requireParentalPIN
                    )
                }
        }
    }

    private var settingsStack: some View {
        NavigationStack {
            IOSSettingsView(
                settings: $appSettings,
                credentials: credentials,
                isRefreshingLibrary: store.isLoading,
                lastLibrarySyncDate: store.lastLibrarySyncDate,
                hiddenCategoriesCount: userStore.hiddenCategoryKeys.count,
                watchHistoryCount: userStore.watchHistory.count,
                learnedSeriesCount: userStore.seriesSkipProfiles.count,
                hasTasteProfile: userStore.tasteProfile.hasCompletedOnboarding || userStore.tasteProfile.hasAnyPreferences,
                tasteSummary: userStore.tasteProfile.summaryText(language: activeLanguage),
                dismissedRecsCount: userStore.tasteProfile.dismissedItemIDs.count,
                onEditProvider: { showingProviderSheet = true },
                onManageProfiles: { showingProfilesSheet = true },
                onConfigureTaste: { showingTasteOnboarding = true },
                onResetDismissedRecs: {
                    userStore.resetDismissedRecommendations()
                    userStore.refreshRecommendations(store: store, settings: userStore.effectiveSettingsForProfile(appSettings))
                },
                onSignOutProvider: {
                    ProviderCredentialsStore.clear()
                    store.clearLibrary()
                    credentials = .empty
                    refreshLANShareState()
                },
                onConfigurePIN: { pinMode = .configure },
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
                onClearWatchHistory: {
                    userStore.clearHistory(playbackURLProvider: resolvePlaybackURL)
                },
                onResetLearnedTimings: {
                    userStore.clearSeriesSkipProfiles()
                },
                activeProfileName: userStore.activeProfile.name
            )
        }
    }

    var body: some View {
        mainNavigationShell
        .tint(activeTheme.accent)
        .environment(\.appLanguage, activeLanguage)
        .environment(\.ozTheme, activeTheme)
        .environment(\.locale, Locale(identifier: activeLanguage.localeIdentifier))
        .environment(\.layoutDirection, activeLanguage.isRTL ? .rightToLeft : .leftToRight)
        .onChange(of: appSettings) { _, updated in
            AppSettingsStore.save(updated)
            downloadManager.setAllowsCellular(updated.downloadOverCellular)
        }
        .sheet(isPresented: $showingProviderSheet) {
            IOSProviderSheet(
                initialCredentials: credentials,
                initialSync: syncWithICloud,
                lanSync: lanSync,
                isDemoMode: store.isDemoMode,
                onTryDemo: {
                    if store.isDemoMode {
                        store.clearLibrary()
                    } else {
                        store.loadDemoCatalog()
                    }
                }
            ) { updated, shouldSync in
                saveProviderCredentials(updated, syncWithICloud: shouldSync)
            }
            .environment(\.appLanguage, activeLanguage)
            .environment(\.ozTheme, activeTheme)
        }
        .sheet(isPresented: $showingFavouritesSheet) {
            favouritesSheet
                .environment(\.appLanguage, activeLanguage)
                .environment(\.ozTheme, activeTheme)
        }
        .sheet(isPresented: $showingDownloadsSheet) {
            IOSDownloadsSheet(downloadManager: downloadManager) { entry in
                playDownloadedEntry(entry)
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
        .fullScreenCover(isPresented: $showingMultiView) {
            MultiViewScreen(
                store: store,
                userLibrary: userStore,
                credentials: credentials,
                initialChannels: [],
                onExpandChannel: { channel, _ in
                    launchPlayback(section: .live, item: channel, queue: store.items[.live] ?? [channel], startOverride: nil)
                }
            )
        }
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
        .sheet(isPresented: $showingProfilesSheet) {
            UserProfilesSheet(
                userLibrary: userStore,
                parentalPIN: appSettings.parentalPIN
            ) { _ in
                userStore.refreshRecommendations(
                    store: store,
                    settings: userStore.effectiveSettingsForProfile(appSettings)
                )
            }
        }
        .sheet(isPresented: $showingTasteOnboarding) {
            IOSTasteOnboardingSheet(
                initialProfile: userStore.tasteProfile,
                defaultLanguageCode: activeLanguage.rawValue,
                libraryItems: store.items,
                categories: store.categories,
                hiddenCategoryKeys: userStore.hiddenCategoryKeys
            ) { updatedProfile in
                userStore.updateTasteProfile(updatedProfile)
                userStore.refreshRecommendations(store: store, settings: userStore.effectiveSettingsForProfile(appSettings))
            }
            .environment(\.appLanguage, activeLanguage)
            .environment(\.ozTheme, activeTheme)
        }
        .task(id: "\(store.lastLibrarySyncDate?.timeIntervalSince1970 ?? 0)-\(userStore.activeProfile.id)-\(userStore.tasteProfile.updatedAt.timeIntervalSince1970)-\(userStore.watchHistory.count)-\(userStore.favourites.count)-\(userStore.watchLater.count)-\(userStore.hiddenCategoryKeys.count)-\(appSettings.maxMovieRating)-\(appSettings.hasParentalPIN)") {
            userStore.refreshRecommendations(store: store, settings: userStore.effectiveSettingsForProfile(appSettings))
        }
        .sheet(isPresented: Binding(get: { pinMode != nil }, set: { if !$0 { pinMode = nil; pendingUnlockedAction = nil } })) {
            if let mode = pinMode {
                IOSPINPromptSheet(
                    mode: mode,
                    currentPIN: appSettings.parentalPIN,
                    onSavePIN: { appSettings.parentalPIN = $0 },
                    onRemovePIN: {
                        appSettings.parentalPIN = ""
                        appSettings.maxMovieRating = "all"
                    },
                    onUnlocked: {
                        let action = pendingUnlockedAction
                        pendingUnlockedAction = nil
                        action?()
                    }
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
                urlProvider: { item in
                    resolvePlaybackURL(for: item, section: session.section)
                }
            )
            .environment(\.appLanguage, activeLanguage)
            .environment(\.ozTheme, activeTheme)
        }
        .overlay(alignment: .bottom) {
            if activePlayback == nil && !showingDownloadsSheet {
                iosFloatingDownloadPopup
            }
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
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: OzOTVLaunchNotification.playChannelName)) { note in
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
            if let latest = userStore.continueWatching.first {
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
                let parts = id.split(separator: "::").map(String.init)
                if parts.count == 3, let fav = userStore.favourites.first(where: { $0.section.id == parts[1] && $0.item.id == parts[2] }) {
                    launchPlayback(section: fav.section, item: fav.item, queue: [fav.item], startOverride: nil)
                }
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else {
                lanSync.stopSharing()
                return
            }
            if syncWithICloud {
                userStore.syncFromICloud()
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
            refreshLANShareState()
        }
        .task {
            downloadManager.setAllowsCellular(appSettings.downloadOverCellular)
            syncWithICloud = ProviderCredentialsStore.isICloudSyncEnabled()
            credentials = ProviderCredentialsStore.load()
            if credentials.isComplete {
                SavedProvidersStore.upsert(credentials: credentials, syncToICloud: syncWithICloud)
            }
            userStore.syncFromICloud()
            userStore.indexSpotlightItems(downloads: downloadManager.downloads)
            refreshLANShareState()

            if !didApplyStartTab {
                didApplyStartTab = true
                if appSettings.startScreen == "live" {
                    selectedTab = .live
                } else if appSettings.startScreen == "favourites" {
                    showingFavouritesSheet = true
                }
            }

            if credentials.isComplete {
                await store.connect(
                    credentials: credentials,
                    refreshIntervalHours: appSettings.libraryRefreshHours,
                    lowDataActive: isLowDataActive
                )
            }
        }
    }

    // MARK: - Home Screen

    private var homeView: some View {
        let query = homeSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let searchResults = query.isEmpty ? [] : LibrarySearchScope.library.results(matching: query, items: store.items)

        return Group {
            if !credentials.isComplete && !store.isDemoMode {
                emptyProviderPrompt
            } else if !query.isEmpty {
                searchResultsList(searchResults)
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
                        // Quick Library Overview Cards at top
                        HStack(spacing: 10) {
                            sectionQuickTile(.live, icon: "dot.radiowaves.left.and.right", tab: .live)
                            sectionQuickTile(.movies, icon: "film.fill", tab: .movies)
                            sectionQuickTile(.series, icon: "tv.fill", tab: .series)
                        }
                        .padding(.horizontal)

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

                        // Single unified Continue Watching section (Hero + remaining rail together), or Featured Hero when empty
                        if appSettings.showContinueWatchingOnHome, !userStore.continueWatching.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(t("Continue Watching"))
                                    .font(.title3.bold())
                                    .padding(.horizontal)
                                iosCinemaHeroBanner
                                if userStore.continueWatching.count > 1 {
                                    continueWatchingShelf
                                }
                            }
                        } else {
                            iosCinemaHeroBanner
                        }

                        if !userStore.watchLater.isEmpty {
                            watchLaterShelf
                        }

                        if downloadManager.hasAnyItems {
                            downloadsShelf
                        }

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

                        let recs = userStore.recommendations
                        if !recs.liveSports.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Label(t("Live Sports"), systemImage: "sportscourt.fill")
                                    .font(.title3.bold())
                                    .padding(.horizontal)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(alignment: .top, spacing: 12) {
                                        ForEach(recs.liveSports) { ch in
                                            let isFav = userStore.isFavourite(ch, in: .live)
                                            posterNavItem(ch, section: .live, queue: recs.liveSports)
                                                .frame(width: 144)
                                                .contextMenu {
                                                    Button {
                                                        userStore.toggleFavourite(ch, in: .live, playbackURLProvider: { target, sec in
                                                            store.playbackURL(for: target, section: sec, server: credentials.server, username: credentials.username, password: credentials.password)
                                                        })
                                                    } label: {
                                                        Label(isFav ? t("Remove from Favourites") : t("Add to Favourites"), systemImage: isFav ? "heart.slash" : "heart")
                                                    }
                                                    Button {
                                                        userStore.markAlreadyWatched(ch, in: .live, playbackURLProvider: { target, sec in
                                                            store.playbackURL(for: target, section: sec, server: credentials.server, username: credentials.username, password: credentials.password)
                                                        })
                                                        userStore.refreshRecommendations(store: store, settings: appSettings)
                                                    } label: {
                                                        Label(t("Already Watched"), systemImage: "checkmark.circle")
                                                    }
                                                    Button(role: .destructive) {
                                                        userStore.dismissRecommendation(ch, in: .live)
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

                        if !userStore.favourites.isEmpty {
                            favouritesShelf
                        }

                        if let recentMovies = store.items[.movies], !recentMovies.isEmpty {
                            featuredPosterShelf(title: t("Movies"), section: .movies, items: Array(recentMovies.prefix(16)))
                        }

                        if let recentSeries = store.items[.series], !recentSeries.isEmpty {
                            featuredPosterShelf(title: t("Series"), section: .series, items: Array(recentSeries.prefix(16)))
                        }
                    }
                    .padding(.vertical, 14)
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
                        Image(systemName: "heart.fill").foregroundStyle(.pink)
                    }
                }
                Button {
                    showingProviderSheet = true
                } label: {
                    Image(systemName: "server.rack")
                }
            }
        }
    }

    @ViewBuilder
    private var iosCinemaHeroBanner: some View {
        if appSettings.showContinueWatchingOnHome, let entry = userStore.continueWatching.first {
            let subtitle: String = {
                if let ep = entry.episode {
                    let s = entry.seasonNumber.map { "S\($0) · " } ?? ""
                    return "\(s)\(ep.episodeTitle())"
                }
                return entry.section.localizedName(in: activeLanguage)
            }()
            Button {
                playHistoryEntry(entry, startFromBeginning: false)
            } label: {
                ZStack(alignment: .bottomLeading) {
                    heroBackdropImage(urls: [entry.item.backdrop, entry.item.artwork], height: useIPadSidebar ? 280 : 204)
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.45), .black.opacity(0.90)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text(t("Resume").uppercased())
                                .font(.caption2.weight(.heavy))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(activeTheme.accent, in: Capsule())
                            if let ratingStr = TopShelfEntry.formatRating(entry.item.rating) {
                                Text("★ \(ratingStr)")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.yellow)
                            }
                        }
                        Text(entry.item.name)
                            .font(.title3.weight(.bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        HStack(spacing: 10) {
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.8))
                                .lineLimit(1)
                            Spacer()
                            Label(t("Resume"), systemImage: "play.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(.white, in: Capsule())
                        }
                        if let prog = entry.progress, prog > 0.01 {
                            ProgressView(value: prog)
                                .tint(activeTheme.accent)
                        }
                    }
                    .padding(14)
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(.white.opacity(0.14), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .padding(.horizontal)
        } else if let featured = store.items[.movies]?.first(where: { $0.backdrop != nil || $0.artwork != nil }) {
            Button {
                launchPlayback(section: .movies, item: featured, queue: Array((store.items[.movies] ?? [featured]).prefix(20)), startOverride: nil)
            } label: {
                ZStack(alignment: .bottomLeading) {
                    heroBackdropImage(urls: [featured.backdrop, featured.artwork], height: useIPadSidebar ? 280 : 204)
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.42), .black.opacity(0.90)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text(t("Featured").uppercased())
                                .font(.caption2.weight(.heavy))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(activeTheme.accent, in: Capsule())
                            if let ratingStr = TopShelfEntry.formatRating(featured.rating) {
                                Text("★ \(ratingStr)")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.yellow)
                            }
                            ForEach(TopShelfEntry.inferQualityTags(from: featured.name).prefix(2), id: \.self) { tag in
                                Text(tag)
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(.white.opacity(0.18), in: Capsule())
                            }
                        }
                        HStack {
                            Text(featured.name)
                                .font(.title3.weight(.bold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Spacer()
                            Label(t("Play"), systemImage: "play.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(.white, in: Capsule())
                        }
                    }
                    .padding(14)
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(.white.opacity(0.14), lineWidth: 1)
                )
            }
            .buttonStyle(.plain)
            .padding(.horizontal)
        }
    }

    private func heroBackdropImage(urls: [URL?], height: CGFloat) -> some View {
        let primary = urls.compactMap { $0 }.first
        let fallbacks = Array(urls.compactMap { $0 }.dropFirst())
        return LinearGradient(
            colors: [Color(red: 0.11, green: 0.15, blue: 0.24), Color(red: 0.06, green: 0.09, blue: 0.14)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .overlay {
            IOSArtworkImage(url: primary, fallbackURLs: fallbacks, title: "", aspectRatio: nil, contentMode: .fill)
        }
        .clipped()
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
                store.loadDemoCatalog()
            } label: {
                Label(t("Try Demo Streams"), systemImage: "play.rectangle.on.rectangle")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .tint(.white.opacity(0.85))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sectionQuickTile(_ section: LibrarySection, icon: String, tab: IOSTab) -> some View {
        let count = store.items[section]?.count ?? 0
        return Button {
            selectedTab = tab
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: icon)
                    .font(.headline)
                    .foregroundStyle(activeTheme.accent)
                Text(section.localizedName(in: activeLanguage))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("\(count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var continueWatchingShelf: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(Array(userStore.continueWatching.dropFirst().prefix(12))) { entry in
                        Button {
                            playHistoryEntry(entry, startFromBeginning: false)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ZStack(alignment: .bottomLeading) {
                                    IOSArtworkImage(
                                        url: entry.item.backdrop ?? entry.item.artwork,
                                        fallbackURLs: [entry.item.artwork],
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
                                userStore.markAlreadyWatched(entry.item, in: entry.section, playbackURLProvider: resolvePlaybackURL)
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
                }
                .padding(.horizontal)
            }
    }

    private var favouritesShelf: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(t("Favourites"))
                    .font(.title3.bold())
                Spacer()
                Button(t("See All")) { showingFavouritesSheet = true }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(activeTheme.accent)
            }
            .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(userStore.favourites.prefix(15)) { fav in
                        posterNavItem(fav.item, section: fav.section, queue: store.items[fav.section] ?? [fav.item])
                            .frame(width: 112)
                    }
                }
                .padding(.horizontal)
            }
        }
    }

    private var watchLaterShelf: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(t("Watch Later"), systemImage: "bookmark.fill")
                    .font(.title3.bold())
                Spacer()
                Text("\(userStore.watchLater.count)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(userStore.watchLater) { entry in
                        let queue = userStore.watchLater.filter { $0.section == entry.section }.map(\.item)
                        let isFav = userStore.isFavourite(entry.item, in: entry.section)
                        posterNavItem(entry.item, section: entry.section, queue: queue)
                            .frame(width: 116)
                            .contextMenu {
                                Button(role: .destructive) {
                                    userStore.toggleWatchLater(entry.item, in: entry.section, playbackURLProvider: resolvePlaybackURL)
                                    userStore.refreshRecommendations(store: store, settings: appSettings)
                                } label: {
                                    Label(t("Remove from Watch Later"), systemImage: "bookmark.slash")
                                }
                                Button {
                                    userStore.toggleFavourite(entry.item, in: entry.section, playbackURLProvider: resolvePlaybackURL)
                                } label: {
                                    Label(isFav ? t("Remove from Favourites") : t("Add to Favourites"), systemImage: isFav ? "heart.slash" : "heart")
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
                                    userStore.markAlreadyWatched(entry.item, in: entry.section, playbackURLProvider: resolvePlaybackURL)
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
                HStack(alignment: .top, spacing: 12) {
                    ForEach(downloadManager.activeJobs) { job in
                        Button {
                            showingDownloadsSheet = true
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                IOSArtworkImage(url: job.parentSeries?.artwork ?? job.item.artwork, title: job.displayTitle, aspectRatio: 2 / 3)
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
                                    title: entry.displayTitle,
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
                HStack(alignment: .top, spacing: 12) {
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
                                userStore.toggleFavourite(rec.item, in: rec.section, playbackURLProvider: { target, sec in
                                    store.playbackURL(for: target, section: sec, server: credentials.server, username: credentials.username, password: credentials.password)
                                })
                            } label: {
                                Label(isFav ? t("Remove from Favourites") : t("Add to Favourites"), systemImage: isFav ? "heart.slash" : "heart")
                            }
                            let isWL = userStore.isWatchLater(rec.item, in: rec.section)
                            Button {
                                userStore.toggleWatchLater(rec.item, in: rec.section, playbackURLProvider: resolvePlaybackURL)
                                userStore.refreshRecommendations(store: store, settings: appSettings)
                            } label: {
                                Label(isWL ? t("Remove from Watch Later") : t("Watch Later"), systemImage: isWL ? "bookmark.slash" : "bookmark")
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
                                userStore.markAlreadyWatched(rec.item, in: rec.section, playbackURLProvider: resolvePlaybackURL)
                                userStore.refreshRecommendations(store: store, settings: appSettings)
                            } label: {
                                Label(t("Already Watched"), systemImage: "checkmark.circle")
                            }
                            Button(role: .destructive) {
                                userStore.dismissRecommendation(rec.item, in: rec.section)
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
        let historyProgress = isLive ? nil : userStore.historyEntry(for: item.id, in: section)?.progress
        let ratingText = isLive ? nil : TopShelfEntry.formatRating(item.rating)
        let qualityTag = isLive ? nil : TopShelfEntry.inferQualityTags(from: item.name).first
        return VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .bottomLeading) {
                IOSArtworkImage(
                    url: item.artwork,
                    title: item.name,
                    aspectRatio: isLive ? 16 / 10 : 2 / 3,
                    contentMode: isLive ? .fit : .fill
                )
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                if let dlJob {
                    VStack(spacing: 4) {
                        HStack(spacing: 4) {
                            Image(systemName: dlJob.state == .paused ? "pause.fill" : "arrow.down")
                                .font(.system(size: 9, weight: .bold))
                            Text("\(Int(dlJob.progress * 100))%")
                                .font(.caption2.weight(.bold).monospacedDigit())
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.75), in: Capsule())
                        ProgressView(value: dlJob.progress)
                            .tint(dlJob.state == .paused ? .orange : activeTheme.accent)
                    }
                    .padding(6)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        if isDL {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.green)
                                .padding(4)
                                .background(.black.opacity(0.72), in: Circle())
                        }
                        if let prog = historyProgress, prog > 0.02, prog < 0.95 {
                            ProgressView(value: prog)
                                .tint(activeTheme.accent)
                        }
                    }
                    .padding(6)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let ratingText {
                    Text("★ \(ratingText)")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.yellow)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(.black.opacity(0.76), in: Capsule())
                        .padding(5)
                }
            }
            .overlay(alignment: .topLeading) {
                if let qualityTag {
                    Text(qualityTag)
                        .font(.system(size: 8, weight: .heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(activeTheme.accent.opacity(0.85), in: Capsule())
                        .padding(5)
                }
            }
            Text(item.name)
                .font(.caption.weight(.medium))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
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
                        allItems: (store.items[route.section] ?? []).filter { $0.categoryID == route.category.id },
                        defaultSortAlphabetically: appSettings.defaultSortAlphabetically,
                        showMovieDetailsScreen: appSettings.showMovieDetailsScreen,
                        userStore: userStore,
                        downloadManager: downloadManager,
                        store: store,
                        credentials: credentials,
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
                        onPlayEpisode: { episode, season, queue, override in
                            launchPlayback(
                                section: .series,
                                item: episode,
                                parentSeries: route.series,
                                seasonNumber: season,
                                queue: queue,
                                startOverride: override
                            )
                        },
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
                let hits = LibrarySearchScope.section(section).results(matching: query, items: store.items)
                searchResultsList(hits)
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
                    VStack(alignment: .leading, spacing: 12) {
                        if section == .live {
                            // Live Tools & Inline Custom Channel Lists strip (keeps nav bar clean on iPhone)
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    liveToolChip(title: t("TV Guide"), icon: "calendar.day.timeline.left", tint: activeTheme.accent) {
                                        showingTVGuide = true
                                    }
                                    liveToolChip(title: t("Multi-View"), icon: "rectangle.split.2x2", tint: .purple) {
                                        showingMultiView = true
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

    private func searchResultsList(_ results: [LibrarySearchResult]) -> some View {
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

            List(filtered.prefix(150)) { result in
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
        HStack(spacing: 12) {
            IOSArtworkImage(
                url: result.item.artwork,
                title: result.item.name,
                aspectRatio: result.section == .live ? 16 / 10 : 2 / 3,
                contentMode: result.section == .live ? .fit : .fill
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
                        HStack(spacing: 12) {
                            Button {
                                showingFavouritesSheet = false
                                if fav.section == .live {
                                    launchPlayback(section: .live, item: fav.item, queue: store.items[.live] ?? [fav.item], startOverride: nil)
                                } else if fav.section == .movies {
                                    launchPlayback(section: .movies, item: fav.item, queue: [fav.item], startOverride: nil)
                                } else {
                                    if let saved = userStore.historyEntry(for: fav.item.id, in: .series), let ep = saved.episode {
                                        launchPlayback(section: .series, item: ep, parentSeries: fav.item, seasonNumber: saved.seasonNumber, queue: [ep], startOverride: nil)
                                    } else {
                                        selectedTab = .series
                                        seriesSearchText = fav.item.name
                                    }
                                }
                            } label: {
                                HStack(spacing: 12) {
                                    IOSArtworkImage(url: fav.item.artwork, title: fav.item.name, aspectRatio: fav.section == .live ? 16 / 10 : 2 / 3)
                                        .frame(width: 46)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(fav.item.name).font(.subheadline.weight(.semibold))
                                        Text(fav.section.localizedName(in: activeLanguage))
                                            .font(.caption)
                                            .foregroundStyle(activeTheme.accent)
                                    }
                                }
                            }
                            .foregroundStyle(.primary)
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
            .navigationTitle(t("Favourites"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(t("Done")) { showingFavouritesSheet = false }
                }
            }
        }
    }

    // MARK: - Helpers

    private func resolvePlaybackURL(for item: StreamItem, section: LibrarySection) -> URL? {
        if let local = downloadManager.localMediaURL(section: section, itemID: item.id) {
            return local
        }
        return store.playbackURL(
            for: item,
            section: section,
            server: credentials.server,
            username: credentials.username,
            password: credentials.password
        )
    }

    private func playDownloadedEntry(_ entry: DownloadedMediaItem) {
        if entry.section == .series {
            let siblings = downloadManager.downloads
                .filter { $0.section == .series && $0.parentSeries?.id == entry.parentSeries?.id }
                .map(\.item)
            launchPlayback(
                section: .series,
                item: entry.item,
                parentSeries: entry.parentSeries,
                seasonNumber: entry.seasonNumber,
                queue: siblings.isEmpty ? [entry.item] : siblings,
                startOverride: nil
            )
        } else {
            launchPlayback(section: .movies, item: entry.item, queue: [entry.item], startOverride: nil)
        }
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
        }
    }

    private func refreshLANShareState() {
        if syncWithICloud && credentials.isComplete {
            lanSync.startSharing(credentials: credentials)
        } else {
            lanSync.stopSharing()
        }
    }

    private func launchPlayback(
        section: LibrarySection,
        item: StreamItem,
        parentSeries: StreamItem? = nil,
        seasonNumber: String? = nil,
        queue: [StreamItem],
        startOverride: Double?
    ) {
        activePlayback = IOSPlaybackSession(
            section: section,
            item: item,
            parentSeries: parentSeries,
            seasonNumber: seasonNumber,
            queue: queue.isEmpty ? [item] : queue,
            startSecondsOverride: startOverride
        )
    }

    private func playHistoryEntry(_ entry: WatchHistoryEntry, startFromBeginning: Bool) {
        let override: Double? = startFromBeginning ? 0 : nil
        switch entry.section {
        case .live:
            launchPlayback(section: .live, item: entry.item, queue: store.items[.live] ?? [entry.item], startOverride: nil)
        case .movies:
            launchPlayback(section: .movies, item: entry.item, queue: [entry.item], startOverride: override)
        case .series:
            launchPlayback(
                section: .series,
                item: entry.playableItem,
                parentSeries: entry.item,
                seasonNumber: entry.seasonNumber,
                queue: [entry.playableItem],
                startOverride: override
            )
        }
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
    let onPlayLive: (StreamItem, [StreamItem]) -> Void
    let onPlayMovieDirect: (StreamItem, [StreamItem]) -> Void

    @State private var sortAlphabetically: Bool
    @State private var filterText = ""
    @State private var epgByChannelID: [String: EPGNowNext] = [:]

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
        self.onPlayLive = onPlayLive
        self.onPlayMovieDirect = onPlayMovieDirect
        _sortAlphabetically = State(initialValue: section != .live && defaultSortAlphabetically)
    }

    private func t(_ key: String) -> String { L10n.t(key, language: lang) }

    private var displayedItems: [StreamItem] {
        let query = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = query.isEmpty ? allItems : allItems.filter { $0.name.localizedStandardContains(query) }
        guard sortAlphabetically else { return filtered }
        return filtered.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        Group {
            if section == .live {
                List(displayedItems) { channel in
                    let isFav = userStore.isFavourite(channel, in: .live)
                    let nowNext = epgByChannelID[channel.id]
                    Button {
                        onPlayLive(channel, displayedItems)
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
                    .task(id: channel.id) {
                        guard epgByChannelID[channel.id] == nil else { return }
                        let programs = await store.fetchShortEPG(
                            streamID: channel.streamID ?? channel.id,
                            server: credentials.server,
                            username: credentials.username,
                            password: credentials.password
                        )
                        epgByChannelID[channel.id] = EPGNowNext.resolve(from: programs)
                    }
                    .listRowBackground(Color(red: 0.06, green: 0.08, blue: 0.13))
                    .swipeActions {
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
                .listStyle(.plain)
            } else {
                ScrollView {
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 112), spacing: 10)],
                        spacing: 14
                    ) {
                        ForEach(displayedItems) { item in
                            let isFav = userStore.isFavourite(item, in: section)
                            Group {
                                if section == .movies {
                                    if showMovieDetailsScreen {
                                        NavigationLink(value: IOSMovieRoute(movie: item, queue: displayedItems)) {
                                            gridPoster(item, isFav: isFav)
                                        }
                                        .buttonStyle(.plain)
                                    } else {
                                        Button { onPlayMovieDirect(item, displayedItems) } label: {
                                            gridPoster(item, isFav: isFav)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                } else {
                                    NavigationLink(value: IOSSeriesRoute(series: item)) {
                                        gridPoster(item, isFav: isFav)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .contextMenu {
                                Button {
                                    userStore.toggleFavourite(item, in: section, playbackURLProvider: { target, sec in
                                        store.playbackURL(for: target, section: sec, server: credentials.server, username: credentials.username, password: credentials.password)
                                    })
                                } label: {
                                    Label(isFav ? t("Unfavourite") : t("Favourite"), systemImage: isFav ? "heart.slash" : "heart")
                                }
                                if section == .movies || section == .series {
                                    let isWL = userStore.isWatchLater(item, in: section)
                                    Button {
                                        userStore.toggleWatchLater(item, in: section, playbackURLProvider: { target, sec in
                                            store.playbackURL(for: target, section: sec, server: credentials.server, username: credentials.username, password: credentials.password)
                                        })
                                    } label: {
                                        Label(isWL ? t("Remove from Watch Later") : t("Watch Later"), systemImage: isWL ? "bookmark.slash" : "bookmark")
                                    }
                                }
                                Button {
                                    userStore.markAlreadyWatched(item, in: section, playbackURLProvider: { target, sec in
                                        store.playbackURL(for: target, section: sec, server: credentials.server, username: credentials.username, password: credentials.password)
                                    })
                                } label: {
                                    Label(t("Already Watched"), systemImage: "checkmark.circle")
                                }
                                Button(role: .destructive) {
                                    userStore.dismissRecommendation(item, in: section)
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
        .background(Color(red: 0.04, green: 0.05, blue: 0.08).ignoresSafeArea())
        .navigationTitle(category.name)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $filterText, prompt: category.name)
        .toolbar {
            if section != .live {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        sortAlphabetically.toggle()
                    } label: {
                        Image(systemName: sortAlphabetically ? "textformat.abc" : "list.bullet")
                    }
                }
            }
        }
    }

    private func gridPoster(_ item: StreamItem, isFav: Bool) -> some View {
        let dlJob = downloadManager.activeJob(section: section, itemID: item.id)
        let isDL = downloadManager.isDownloaded(section: section, itemID: item.id)
        return VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .topTrailing) {
                IOSArtworkImage(url: item.artwork, title: item.name, aspectRatio: 2 / 3)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                if isFav {
                    Image(systemName: "heart.fill")
                        .font(.caption2)
                        .foregroundStyle(.pink)
                        .padding(5)
                        .background(.black.opacity(0.65), in: Circle())
                        .padding(5)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if let dlJob {
                    VStack(spacing: 4) {
                        HStack(spacing: 4) {
                            Image(systemName: dlJob.state == .paused ? "pause.fill" : "arrow.down")
                                .font(.system(size: 9, weight: .bold))
                            Text("\(Int(dlJob.progress * 100))%")
                                .font(.caption2.weight(.bold).monospacedDigit())
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.75), in: Capsule())
                        ProgressView(value: dlJob.progress)
                            .tint(dlJob.state == .paused ? .orange : theme.accent)
                    }
                    .padding(6)
                } else if isDL {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.green)
                        .padding(4)
                        .background(.black.opacity(0.72), in: Circle())
                        .padding(5)
                }
            }
            Text(item.name)
                .font(.caption.weight(.medium))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
    }
}

