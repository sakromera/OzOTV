import SwiftUI
import UIKit

// MARK: - Shared iOS Artwork & Cards

struct IOSArtworkImage: View {
    let url: URL?
    let title: String
    var aspectRatio: CGFloat = 2 / 3
    var contentMode: ContentMode = .fill

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(red: 0.11, green: 0.15, blue: 0.24), Color(red: 0.06, green: 0.09, blue: 0.14)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            if let url {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .aspectRatio(contentMode: contentMode)
                    default:
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .aspectRatio(aspectRatio, contentMode: .fit)
        .clipped()
    }

    private var placeholder: some View {
        VStack(spacing: 6) {
            Image(systemName: "film")
                .font(.title3)
                .foregroundStyle(.white.opacity(0.35))
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.55))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.horizontal, 6)
        }
    }
}

struct IOSCategoryCard: View {
    @Environment(\.ozTheme) private var theme
    let category: ProviderCategory
    let section: LibrarySection
    let summary: CategoryPreviewSummary?
    let isHidden: Bool

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.10, green: 0.14, blue: 0.22), Color(red: 0.05, green: 0.08, blue: 0.13)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )

            if let urls = summary?.artworkURLs, !urls.isEmpty {
                HStack(spacing: 2) {
                    ForEach(Array(urls.prefix(3).enumerated()), id: \.offset) { _, artURL in
                        AsyncImage(url: artURL) { phase in
                            if case .success(let img) = phase {
                                img.resizable()
                                    .aspectRatio(contentMode: section == .live ? .fit : .fill)
                                    .padding(section == .live ? 8 : 0)
                            } else {
                                Color.white.opacity(0.04)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                    }
                }
                .opacity(section == .live ? 0.55 : 0.72)
            }

            LinearGradient(
                colors: [.clear, .black.opacity(0.86)],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(category.name)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    if isHidden {
                        Image(systemName: "eye.slash.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
                if let count = summary?.itemCount {
                    Text("\(count)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(theme.accent)
                }
            }
            .padding(10)
        }
        .frame(height: 112)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(.white.opacity(0.10), lineWidth: 1)
        )
    }
}

// MARK: - Movie Details

struct IOSMovieDetailView: View {
    @Environment(\.appLanguage) private var lang
    @Environment(\.ozTheme) private var theme

    let movie: StreamItem
    let queue: [StreamItem]
    let store: IPTVStore
    let userStore: UserLibraryStore
    let credentials: ProviderCredentials
    let appSettings: AppSettings
    let onPlay: (StreamItem, [StreamItem], Double?) -> Void
    let onRequirePIN: (@escaping () -> Void) -> Void

    @State private var info: MediaInfoDetails?
    @State private var isLoading = true

    private func t(_ key: String) -> String { L10n.t(key, language: lang) }

    private var savedEntry: WatchHistoryEntry? {
        userStore.historyEntry(for: movie.id, in: .movies)
    }
    private var canResume: Bool {
        guard let entry = savedEntry else { return false }
        return entry.resumeSeconds > 15 && !entry.isCompleted
    }
    private var isFavourite: Bool {
        userStore.isFavourite(movie, in: .movies)
    }
    private var isRestricted: Bool {
        guard appSettings.hasParentalPIN else { return false }
        return ParentalRatingGuard.isRestricted(ageRating: info?.parentsGuide?.ageRating, maxAllowed: appSettings.maxMovieRating)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Hero Backdrop + Poster
                ZStack(alignment: .bottomLeading) {
                    IOSArtworkImage(
                        url: info?.backdropURL ?? movie.backdrop ?? info?.artwork ?? movie.artwork,
                        title: movie.name,
                        aspectRatio: 16 / 9
                    )
                    LinearGradient(colors: [.clear, Color(red: 0.04, green: 0.05, blue: 0.08)], startPoint: .center, endPoint: .bottom)
                    HStack(alignment: .bottom, spacing: 14) {
                        IOSArtworkImage(url: info?.artwork ?? movie.artwork, title: movie.name, aspectRatio: 2 / 3)
                            .frame(width: 92)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .shadow(radius: 8)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(info?.title ?? movie.name)
                                .font(.title3.bold())
                                .foregroundStyle(.white)
                            HStack(spacing: 8) {
                                if let year = info?.releaseYear { Text(year) }
                                if let rating = info?.rating ?? TopShelfEntry.formatRating(movie.rating) {
                                    Label(rating, systemImage: "star.fill").foregroundStyle(.yellow)
                                }
                                if let age = info?.parentsGuide?.ageRating {
                                    Text(age)
                                        .font(.caption2.weight(.bold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.8))
                        }
                    }
                    .padding(14)
                }

                // Primary Actions
                VStack(spacing: 10) {
                    Button {
                        attemptPlay(startFromBeginning: false)
                    } label: {
                        Label(
                            canResume ? "\(t("Resume")) (\(PlaybackClock.format(savedEntry?.resumeSeconds ?? 0)))" : t("Play"),
                            systemImage: isRestricted ? "lock.fill" : "play.fill"
                        )
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(theme.accent)
                    .foregroundStyle(.black)

                    HStack(spacing: 10) {
                        if canResume {
                            Button {
                                attemptPlay(startFromBeginning: true)
                            } label: {
                                Label(t("Start Over"), systemImage: "arrow.counterclockwise")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                        }

                        Button {
                            userStore.toggleFavourite(movie, in: .movies, playbackURLProvider: { item, sec in
                                store.playbackURL(for: item, section: sec, server: credentials.server, username: credentials.username, password: credentials.password)
                            })
                        } label: {
                            Label(isFavourite ? t("Favourited") : t("Favourite"), systemImage: isFavourite ? "heart.fill" : "heart")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(isFavourite ? .pink : .secondary)
                    }
                }
                .padding(.horizontal)

                if isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding()
                } else if let info {
                    VStack(alignment: .leading, spacing: 12) {
                        if let genre = info.genre {
                            Text(genre).font(.caption).foregroundStyle(theme.accent)
                        }
                        if let plot = info.plot {
                            Text(plot).font(.body).foregroundStyle(.white.opacity(0.88))
                        }
                        if let cast = info.cast {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t("Cast")).font(.caption.weight(.bold)).foregroundStyle(.secondary)
                                Text(cast).font(.footnote).foregroundStyle(.white.opacity(0.75))
                            }
                        }
                        if let director = info.director {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t("Director")).font(.caption.weight(.bold)).foregroundStyle(.secondary)
                                Text(director).font(.footnote).foregroundStyle(.white.opacity(0.75))
                            }
                        }
                        if let guide = info.parentsGuide, guide.hasContent {
                            VStack(alignment: .leading, spacing: 6) {
                                Label(t("Parents Guide"), systemImage: "figure.2.and.child.holdinghands")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(theme.accent)
                                if let watchFor = guide.watchFor {
                                    Text(watchFor).font(.footnote).foregroundStyle(.white.opacity(0.82))
                                }
                                if let summary = guide.safetySummary {
                                    Text(summary).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    .padding(.horizontal)
                }
            }
            .padding(.bottom, 28)
        }
        .background(Color(red: 0.04, green: 0.05, blue: 0.08).ignoresSafeArea())
        .navigationTitle(movie.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: movie.id) {
            isLoading = true
            info = await store.fetchMediaInfo(
                item: movie,
                section: .movies,
                seriesDetails: nil,
                server: credentials.server,
                username: credentials.username,
                password: credentials.password
            )
            isLoading = false
        }
    }

    private func attemptPlay(startFromBeginning: Bool) {
        let override: Double? = startFromBeginning ? 0 : nil
        if isRestricted {
            onRequirePIN { onPlay(movie, queue, override) }
        } else {
            onPlay(movie, queue, override)
        }
    }
}

// MARK: - Series Details

struct IOSSeriesDetailView: View {
    @Environment(\.appLanguage) private var lang
    @Environment(\.ozTheme) private var theme

    let series: StreamItem
    let store: IPTVStore
    let userStore: UserLibraryStore
    let credentials: ProviderCredentials
    let appSettings: AppSettings
    let onPlayEpisode: (StreamItem, String, [StreamItem], Double?) -> Void
    let onRequirePIN: (@escaping () -> Void) -> Void

    @State private var details: SeriesDetails?
    @State private var mediaInfo: MediaInfoDetails?
    @State private var selectedSeason: String = ""
    @State private var isLoading = true
    @State private var errorMessage: String?

    private func t(_ key: String) -> String { L10n.t(key, language: lang) }

    private var isFavourite: Bool { userStore.isFavourite(series, in: .series) }
    private var savedEntry: WatchHistoryEntry? { userStore.historyEntry(for: series.id, in: .series) }
    private var seasons: [String] { details?.seasons ?? [] }
    private var episodesInSeason: [StreamItem] { details?.episodes[selectedSeason] ?? [] }
    private var isRestricted: Bool {
        guard appSettings.hasParentalPIN else { return false }
        return ParentalRatingGuard.isRestricted(ageRating: mediaInfo?.parentsGuide?.ageRating, maxAllowed: appSettings.maxMovieRating)
    }

    private func attemptPlay(_ episode: StreamItem, season: String, queue: [StreamItem], override: Double?) {
        if isRestricted {
            onRequirePIN { onPlayEpisode(episode, season, queue, override) }
        } else {
            onPlayEpisode(episode, season, queue, override)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                ZStack(alignment: .bottomLeading) {
                    IOSArtworkImage(
                        url: details?.info?.backdropURL ?? mediaInfo?.backdropURL ?? series.backdrop ?? details?.info?.cover ?? series.artwork,
                        title: series.name,
                        aspectRatio: 16 / 9
                    )
                    LinearGradient(colors: [.clear, Color(red: 0.04, green: 0.05, blue: 0.08)], startPoint: .center, endPoint: .bottom)
                    HStack(alignment: .bottom, spacing: 14) {
                        IOSArtworkImage(url: details?.info?.cover ?? mediaInfo?.artwork ?? series.artwork, title: series.name, aspectRatio: 2 / 3)
                            .frame(width: 92)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 6) {
                            Text(details?.info?.name ?? mediaInfo?.title ?? series.name)
                                .font(.title3.bold())
                                .foregroundStyle(.white)
                            HStack(spacing: 8) {
                                if let year = mediaInfo?.releaseYear { Text(year) }
                                if let rating = mediaInfo?.rating ?? MediaInfoParser.cleanRating(details?.info?.rating) ?? TopShelfEntry.formatRating(series.rating) {
                                    Label(rating, systemImage: "star.fill").foregroundStyle(.yellow)
                                }
                                if let age = mediaInfo?.parentsGuide?.ageRating {
                                    Text(age)
                                        .font(.caption2.weight(.bold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
                                }
                                if let genre = details?.info?.genre ?? mediaInfo?.genre, !genre.isEmpty {
                                    Text(genre).lineLimit(1)
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.8))
                        }
                    }
                    .padding(14)
                }

                // Resume / Favourite Actions
                HStack(spacing: 10) {
                    if let resumeEp = savedEntry?.episode ?? episodesInSeason.first {
                        let seasonForEp = details?.seasonNumber(containing: resumeEp.id) ?? selectedSeason
                        let queue = details?.allEpisodes ?? episodesInSeason
                        Button {
                            attemptPlay(resumeEp, season: seasonForEp, queue: queue, override: nil)
                        } label: {
                            Label(
                                savedEntry?.episode != nil ? t("Resume") : t("Play"),
                                systemImage: isRestricted ? "lock.fill" : "play.fill"
                            )
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(theme.accent)
                        .foregroundStyle(.black)
                    }

                    Button {
                        userStore.toggleFavourite(series, in: .series, playbackURLProvider: { item, sec in
                            store.playbackURL(for: item, section: sec, server: credentials.server, username: credentials.username, password: credentials.password)
                        })
                    } label: {
                        Image(systemName: isFavourite ? "heart.fill" : "heart")
                            .padding(.vertical, 10)
                            .padding(.horizontal, 6)
                    }
                    .buttonStyle(.bordered)
                    .tint(isFavourite ? .pink : .secondary)
                }
                .padding(.horizontal)

                if let plot = details?.info?.plot ?? mediaInfo?.plot, !plot.isEmpty {
                    Text(plot)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.84))
                        .padding(.horizontal)
                }

                if let guide = mediaInfo?.parentsGuide, guide.hasContent {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label(t("Parents Guide"), systemImage: "figure.2.and.child.holdinghands")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(theme.accent)
                            Spacer()
                            if let score = guide.safetyScore {
                                Text("\(score)/100")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(score >= 75 ? .green : (score >= 50 ? .orange : .red))
                            }
                        }
                        if let watchFor = guide.watchFor {
                            Text(watchFor).font(.footnote).foregroundStyle(.white.opacity(0.82))
                        }
                        if let summary = guide.safetySummary {
                            Text(summary).font(.caption).foregroundStyle(.secondary)
                        }
                        if let themes = guide.themesSummary {
                            Text(themes).font(.caption).foregroundStyle(.secondary.opacity(0.85))
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                    .padding(.horizontal)
                }

                if isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding()
                } else if let errorMessage {
                    Text(errorMessage).foregroundStyle(.orange).padding(.horizontal)
                } else if !seasons.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(seasons, id: \.self) { season in
                                Button {
                                    selectedSeason = season
                                } label: {
                                    Text("\(t("Season")) \(season)")
                                        .font(.subheadline.weight(.semibold))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(
                                            selectedSeason == season ? theme.accent : Color.white.opacity(0.10),
                                            in: Capsule()
                                        )
                                        .foregroundStyle(selectedSeason == season ? .black : .white)
                                }
                            }
                        }
                        .padding(.horizontal)
                    }

                    LazyVStack(spacing: 10) {
                        ForEach(episodesInSeason) { ep in
                            let isCurrentSaved = savedEntry?.episode?.id == ep.id
                            Button {
                                attemptPlay(ep, season: selectedSeason, queue: details?.allEpisodes ?? episodesInSeason, override: nil)
                            } label: {
                                HStack(spacing: 12) {
                                    IOSArtworkImage(url: ep.artwork ?? series.artwork, title: ep.name, aspectRatio: 16 / 9)
                                        .frame(width: 112)
                                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(ep.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                        if isCurrentSaved, let prog = savedEntry?.progress, prog > 0.02 {
                                            ProgressView(value: prog)
                                                .tint(theme.accent)
                                        }
                                    }
                                    Spacer()
                                    Image(systemName: "play.circle.fill")
                                        .font(.title2)
                                        .foregroundStyle(theme.accent)
                                }
                                .padding(10)
                                .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal)
                }
            }
            .padding(.bottom, 28)
        }
        .background(Color(red: 0.04, green: 0.05, blue: 0.08).ignoresSafeArea())
        .navigationTitle(series.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: series.id) {
            isLoading = true
            errorMessage = nil
            var loadedDetails: SeriesDetails?
            do {
                let loaded = try await store.fetchSeriesDetails(
                    seriesID: series.streamID ?? series.id,
                    server: credentials.server,
                    username: credentials.username,
                    password: credentials.password
                )
                loadedDetails = loaded
                details = loaded
                if let savedSeason = savedEntry?.seasonNumber, loaded.seasons.contains(savedSeason) {
                    selectedSeason = savedSeason
                } else {
                    selectedSeason = loaded.seasons.first ?? ""
                }
            } catch {
                errorMessage = error.localizedDescription
            }
            isLoading = false
            mediaInfo = await store.fetchMediaInfo(
                item: series,
                section: .series,
                seriesDetails: loadedDetails,
                server: credentials.server,
                username: credentials.username,
                password: credentials.password
            )
        }
    }
}

// MARK: - Provider Setup Sheet (with Nearby Apple TV Wi-Fi Import)

struct IOSProviderSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var lang
    @Environment(\.ozTheme) private var theme

    let initialCredentials: ProviderCredentials
    let initialSync: Bool
    let lanSync: NearbyProviderSync
    let isDemoMode: Bool
    let onTryDemo: (() -> Void)?
    let onSave: (ProviderCredentials, Bool) -> Void

    @State private var server: String
    @State private var username: String
    @State private var password: String
    @State private var syncWithICloud: Bool
    @State private var savedProviders: [SavedProviderProfile] = []
    @State private var importStatus: String?

    init(
        initialCredentials: ProviderCredentials,
        initialSync: Bool,
        lanSync: NearbyProviderSync,
        isDemoMode: Bool = false,
        onTryDemo: (() -> Void)? = nil,
        onSave: @escaping (ProviderCredentials, Bool) -> Void
    ) {
        self.initialCredentials = initialCredentials
        self.initialSync = initialSync
        self.lanSync = lanSync
        self.isDemoMode = isDemoMode
        self.onTryDemo = onTryDemo
        self.onSave = onSave
        _server = State(initialValue: initialCredentials.server)
        _username = State(initialValue: initialCredentials.username)
        _password = State(initialValue: initialCredentials.password)
        _syncWithICloud = State(initialValue: initialSync)
    }

    private func t(_ key: String) -> String { L10n.t(key, language: lang) }

    var body: some View {
        NavigationStack {
            Form {
                if !savedProviders.isEmpty {
                    Section(t("Saved Providers")) {
                        ForEach(savedProviders) { profile in
                            let isCurrent = profile.credentials.normalized == initialCredentials.normalized && !isDemoMode
                            Button {
                                server = profile.credentials.server
                                username = profile.credentials.username
                                password = profile.credentials.password
                                onSave(profile.credentials, syncWithICloud)
                                dismiss()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(profile.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        Text(profile.credentials.username)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if isCurrent {
                                        Text(t("Active"))
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(theme.accent)
                                    } else {
                                        Text(t("Switch"))
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    savedProviders = SavedProvidersStore.remove(id: profile.id, syncToICloud: syncWithICloud)
                                } label: {
                                    Label(t("Remove"), systemImage: "trash")
                                }
                            }
                        }
                    }
                }

                if !lanSync.discoveredPeers.isEmpty {
                    Section(t("Nearby Devices on Wi-Fi")) {
                        ForEach(lanSync.discoveredPeers) { peer in
                            Button {
                                lanSync.importCredentials(from: peer) { imported in
                                    guard let imported else {
                                        importStatus = lanSync.statusMessage
                                        return
                                    }
                                    server = imported.server
                                    username = imported.username
                                    password = imported.password
                                    onSave(imported, syncWithICloud)
                                    dismiss()
                                }
                            } label: {
                                Label(peer.name, systemImage: "appletv.fill")
                                    .foregroundStyle(theme.accent)
                            }
                        }
                    }
                }

                Section(t("Xtream Provider")) {
                    TextField("http://server:port", text: $server)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    TextField(t("Username"), text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField(t("Password"), text: $password)
                }

                Section {
                    Toggle(t("Sync across devices"), isOn: $syncWithICloud)
                    if let onTryDemo {
                        Button {
                            onTryDemo()
                            dismiss()
                        } label: {
                            Label(
                                t(isDemoMode ? "Exit Demo" : "Try Demo Streams"),
                                systemImage: isDemoMode ? "xmark.circle" : "play.rectangle.on.rectangle"
                            )
                            .foregroundStyle(theme.accent)
                        }
                    }
                } footer: {
                    Text(t("OzOTV is a media player only and does not provide channels, playlists, or subscriptions."))
                }

                if let importStatus {
                    Section {
                        Text(importStatus).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(t("Provider"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("Save")) {
                        let creds = ProviderCredentials(server: server, username: username, password: password).normalized
                        onSave(creds, syncWithICloud)
                        dismiss()
                    }
                    .disabled(server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .onAppear {
                savedProviders = SavedProvidersStore.load(includeICloud: syncWithICloud)
                lanSync.startBrowsing()
            }
            .onDisappear { lanSync.stopBrowsing() }
        }
    }
}

// MARK: - Parental PIN Sheet

struct IOSPINPromptSheet: View {
    enum Mode { case configure, unlock }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var lang

    let mode: Mode
    let currentPIN: String
    let onSavePIN: (String) -> Void
    let onRemovePIN: () -> Void
    let onUnlocked: () -> Void

    @State private var pinInput = ""
    @State private var errorText: String?

    private func t(_ key: String) -> String { L10n.t(key, language: lang) }

    var body: some View {
        NavigationStack {
            Form {
                Section(mode == .configure ? t("Set 4-Digit Parental PIN") : t("Enter Parental PIN")) {
                    SecureField("0000", text: $pinInput)
                        .keyboardType(.numberPad)
                        .onChange(of: pinInput) { _, val in
                            let filtered = val.filter(\.isNumber)
                            if filtered.count > 4 {
                                pinInput = String(filtered.prefix(4))
                            } else if filtered != val {
                                pinInput = filtered
                            }
                        }
                    if let errorText {
                        Text(errorText).font(.caption).foregroundStyle(.red)
                    }
                }

                if mode == .configure && currentPIN.count == 4 {
                    Section {
                        Button(t("Remove Parental PIN"), role: .destructive) {
                            onRemovePIN()
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(t("Parental Controls"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(mode == .configure ? t("Save") : t("Unlock")) {
                        if mode == .configure {
                            onSavePIN(pinInput)
                            dismiss()
                        } else if pinInput == currentPIN {
                            dismiss()
                            onUnlocked()
                        } else {
                            errorText = t("Incorrect PIN")
                            pinInput = ""
                        }
                    }
                    .disabled(pinInput.count != 4)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - Settings Screen

struct IOSSettingsView: View {
    @Environment(\.appLanguage) private var lang
    @Environment(\.ozTheme) private var theme

    @Binding var settings: AppSettings
    let credentials: ProviderCredentials
    let isRefreshingLibrary: Bool
    let lastLibrarySyncDate: Date?
    let hiddenCategoriesCount: Int
    let watchHistoryCount: Int
    let learnedSeriesCount: Int
    let onEditProvider: () -> Void
    let onSignOutProvider: () -> Void
    let onConfigurePIN: () -> Void
    let onRefreshLibrary: () async -> Void
    let onUnhideAllCategories: () -> Void
    let onClearWatchHistory: () -> Void
    let onResetLearnedTimings: () -> Void

    @State private var showAdvanced = false

    private func t(_ key: String) -> String { L10n.t(key, language: lang) }

    private var lastSyncRelative: String? {
        guard let lastLibrarySyncDate else { return nil }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: lang.localeIdentifier)
        formatter.unitsStyle = .short
        return formatter.localizedString(for: lastLibrarySyncDate, relativeTo: .now)
    }

    var body: some View {
        Form {
            // 1. Provider & Library
            Section(t("PROVIDER & LIBRARY")) {
                HStack {
                    Text(t("Server"))
                    Spacer()
                    Text(credentials.server.isEmpty ? t("No provider configured") : credentials.server)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Button(t("Edit Provider"), action: onEditProvider)

                Button {
                    Task { await onRefreshLibrary() }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t("Refresh Library Now"))
                            if let lastSyncRelative {
                                Text(lastSyncRelative)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        if isRefreshingLibrary {
                            ProgressView()
                        } else {
                            Text(t("Refresh Now")).foregroundStyle(theme.accent)
                        }
                    }
                }
                .disabled(isRefreshingLibrary || !credentials.isComplete)

                if credentials.isComplete {
                    Button(t("Sign Out"), role: .destructive, action: onSignOutProvider)
                }
            }

            // 2. Everyday Playback Essentials
            Section(t("PLAYBACK")) {
                Picker(t("Preferred Audio Language"), selection: $settings.preferredAudioLanguage) {
                    Text(t("System Default")).tag("system")
                    Text(t("English")).tag("en")
                    Text(t("Arabic")).tag("ar")
                }
                Picker(t("Preferred Subtitle Language"), selection: $settings.preferredSubtitleLanguage) {
                    Text(t("Off")).tag("off")
                    Text(t("System Default")).tag("system")
                    Text(t("English")).tag("en")
                    Text(t("Arabic")).tag("ar")
                }
                Picker(t("Subtitle Size"), selection: $settings.subtitleSize) {
                    Text(t("Small")).tag("small")
                    Text(t("Medium")).tag("medium")
                    Text(t("Large")).tag("large")
                }
                Picker(t("Low Data Mode"), selection: $settings.lowDataMode) {
                    Text(t("Off")).tag("off")
                    Text(t("Auto (Cellular / System)")).tag("cellular")
                    Text(t("Always On")).tag("on")
                }
                Toggle(t("Auto-Play Next Episode"), isOn: $settings.autoPlayNextEpisode)
            }

            // 3. Appearance & Language
            Section(t("APPEARANCE & LANGUAGE")) {
                Picker(t("App Language"), selection: $settings.appLanguage) {
                    ForEach(AppLanguage.allCases, id: \.rawValue) { language in
                        Text(language == .system ? t("System Default") : language.displayName)
                            .tag(language.rawValue)
                    }
                }
                Picker(t("Accent Theme"), selection: $settings.accentTheme) {
                    Text(t("Cyan Cinema")).tag("cyan")
                    Text(t("Crimson")).tag("crimson")
                    Text(t("Amber Gold")).tag("amber")
                    Text(t("Emerald")).tag("emerald")
                }
            }

            // 4. Parental Controls
            Section(t("PARENTAL CONTROLS")) {
                Button(action: onConfigurePIN) {
                    HStack {
                        Text(t("Parental PIN"))
                        Spacer()
                        Text(settings.hasParentalPIN ? t("Enabled") : t("Off"))
                            .foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(.primary)

                if settings.hasParentalPIN {
                    Picker(t("Allowed Movie Rating"), selection: $settings.maxMovieRating) {
                        Text(t("All Movies")).tag("all")
                        Text(t("Up to PG-13")).tag("PG-13")
                        Text(t("Up to PG")).tag("PG")
                    }
                }
            }

            // 5. Collapsed Advanced Settings
            Section {
                DisclosureGroup(isExpanded: $showAdvanced) {
                    Picker(t("Start Screen on Launch"), selection: $settings.startScreen) {
                        Text(t("Home")).tag("home")
                        Text(t("Live TV")).tag("live")
                        Text(t("Favourites")).tag("favourites")
                    }
                    Toggle(t("Default Category Sort"), isOn: $settings.defaultSortAlphabetically)
                    Toggle(t("Continue Watching on Home"), isOn: $settings.showContinueWatchingOnHome)
                    Toggle(t("Movie Details Screen"), isOn: $settings.showMovieDetailsScreen)

                    Picker(t("Skip Step"), selection: $settings.skipStepSeconds) {
                        Text("15s").tag(15)
                        Text("30s").tag(30)
                        Text("60s").tag(60)
                        Text("120s").tag(120)
                    }
                    Picker(t("Live Stream Buffer"), selection: $settings.liveCachingMs) {
                        Text(t("Low Latency (0.6s)")).tag(600)
                        Text(t("Balanced (1.5s)")).tag(1500)
                        Text(t("Stable (3.0s)")).tag(3000)
                    }
                    Stepper(value: $settings.audioDelayMs, in: -500...500, step: 50) {
                        HStack {
                            Text(t("Audio Delay"))
                            Spacer()
                            Text("\(settings.audioDelayMs > 0 ? "+" : "")\(settings.audioDelayMs) ms")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Picker(t("HUD Auto-Hide"), selection: $settings.hudAutoHideSeconds) {
                        Text("4s").tag(4)
                        Text("6s").tag(6)
                        Text("10s").tag(10)
                        Text(t("Never")).tag(0)
                    }
                    Toggle(t("Hardware Video Decoding"), isOn: $settings.hardwareDecoding)
                    Picker(t("End Credits Lead Time"), selection: $settings.endCreditsLeadSeconds) {
                        Text(t("Off")).tag(0)
                        Text("1m").tag(60)
                        Text("2m").tag(120)
                        Text("4m").tag(240)
                    }
                    Picker(t("Library Auto-Refresh"), selection: $settings.libraryRefreshHours) {
                        Text(t("Every 6 Hours")).tag(6)
                        Text(t("Every 12 Hours")).tag(12)
                        Text(t("Every 24 Hours")).tag(24)
                        Text(t("Every 3 Days")).tag(72)
                        Text(t("Weekly")).tag(168)
                        Text(t("Manual Only")).tag(-1)
                        Text(t("Every Launch")).tag(0)
                    }

                    Button {
                        onUnhideAllCategories()
                    } label: {
                        HStack {
                            Text(t("Hidden Categories"))
                            Spacer()
                            Text(hiddenCategoriesCount > 0 ? "\(hiddenCategoriesCount)" : t("None Hidden"))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(hiddenCategoriesCount == 0)

                    Button(role: .destructive) {
                        onClearWatchHistory()
                    } label: {
                        HStack {
                            Text(t("Watch History & Continue Watching"))
                            Spacer()
                            Text(watchHistoryCount > 0 ? "\(watchHistoryCount)" : t("Empty"))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(watchHistoryCount == 0)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t("Advanced Settings"))
                            .font(.body.weight(.semibold))
                        Text(t("Startup, buffering, audio delay & data"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text(t("ADVANCED"))
            }

            // 6. About & Legal
            Section(t("ABOUT & LEGAL")) {
                let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
                let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
                VStack(alignment: .leading, spacing: 6) {
                    Text("OzOTV  •  v\(version) (\(build))")
                        .font(.subheadline.weight(.semibold))
                    Text(t("OzOTV is a media player only and does not provide channels, playlists, or subscriptions."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(t("Powered by VLCKit (LGPLv2.1+)"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 4)
            }
        }
        .navigationTitle(t("Settings"))
    }
}
