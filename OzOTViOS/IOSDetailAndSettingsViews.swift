import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Shared iOS Artwork & Cards

struct IOSArtworkImage: View {
    let urls: [URL]
    let title: String
    var aspectRatio: CGFloat? = 2 / 3
    var contentMode: ContentMode = .fill
    var allowIMDbRescue: Bool? = nil
    var showsTitleInFallback: Bool = false

    @State private var loadedImage: UIImage?
    @State private var didFinishLoading = false

    init(
        url: URL?,
        fallbackURLs: [URL?] = [],
        title: String,
        aspectRatio: CGFloat? = 2 / 3,
        contentMode: ContentMode = .fill,
        allowIMDbRescue: Bool? = nil,
        showsTitleInFallback: Bool = false
    ) {
        var seen = Set<String>()
        var valid: [URL] = []
        for candidate in ([url] + fallbackURLs).compactMap({ $0 }) {
            let scheme = candidate.scheme?.lowercased() ?? ""
            guard scheme == "http" || scheme == "https" || scheme == "file" else { continue }
            if scheme != "file", (candidate.host ?? "").isEmpty { continue }
            if seen.insert(candidate.absoluteString).inserted {
                valid.append(candidate)
            }
        }
        self.urls = valid
        self.title = title
        self.aspectRatio = aspectRatio
        self.contentMode = contentMode
        self.allowIMDbRescue = allowIMDbRescue
        self.showsTitleInFallback = showsTitleInFallback
    }

    private var effectiveAllowRescue: Bool {
        if let explicit = allowIMDbRescue { return explicit }
        // Default: rescue Movie & Series posters/backdrops from IMDb, but skip Live TV channel logos (.fit)
        return contentMode == .fill
    }

    private var taskKey: String {
        "\(urls.map(\.absoluteString).joined(separator: "|"))::\(effectiveAllowRescue ? title : "")"
    }

    @ViewBuilder
    private var backdropBase: some View {
        let base = LinearGradient(
            colors: [Color(red: 0.11, green: 0.15, blue: 0.24), Color(red: 0.06, green: 0.09, blue: 0.14)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        if let aspectRatio {
            base.aspectRatio(aspectRatio, contentMode: .fit)
        } else {
            base.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    var body: some View {
        let displayImage = loadedImage ?? OzArtworkCache.shared.cachedImage(
            urls: urls,
            fallbackTitle: title,
            allowIMDbRescue: effectiveAllowRescue
        )
        // Keep the image in an overlay so .fill images wider/taller than aspectRatio cannot expand parent stacks.
        backdropBase
            .overlay {
                if let displayImage {
                    Image(uiImage: displayImage)
                        .resizable()
                        .aspectRatio(contentMode: contentMode)
                        .transition(.opacity)
                } else if !didFinishLoading {
                    OzShimmerCard(cornerRadius: 0)
                } else {
                    placeholder
                }
            }
            .clipped()
            .task(id: taskKey) {
                if let hit = OzArtworkCache.shared.cachedImage(
                    urls: urls,
                    fallbackTitle: title,
                    allowIMDbRescue: effectiveAllowRescue
                ) {
                    loadedImage = hit
                    didFinishLoading = true
                    return
                }
                didFinishLoading = false
                let result = await OzArtworkCache.shared.loadImage(
                    urls: urls,
                    fallbackTitle: title,
                    allowIMDbRescue: effectiveAllowRescue
                )
                if !result.wasCancelled {
                    loadedImage = result.image
                    didFinishLoading = true
                }
            }
    }

    private var placeholder: some View {
        VStack(spacing: 6) {
            Image(systemName: contentMode == .fit ? "dot.radiowaves.left.and.right" : "film.stack")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white.opacity(0.32))
            if showsTitleInFallback {
                Text(TopShelfEntry.cleanDisplayTitle(title))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.55))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, 6)
            }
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
                        OzResilientImage(
                            urls: [artURL],
                            contentMode: section == .live ? .fit : .fill
                        ) {
                            Color.white.opacity(0.04)
                        }
                        .padding(section == .live ? 8 : 0)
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
    let downloadManager: DownloadManager
    let credentials: ProviderCredentials
    let appSettings: AppSettings
    let onPlay: (StreamItem, [StreamItem], Double?) -> Void
    var onSelectPerson: (InSightPerson) -> Void = { _ in }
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
    private var isWatchLater: Bool {
        userStore.isWatchLater(movie, in: .movies)
    }
    private var isRestricted: Bool {
        let effectiveMax = userStore.effectiveMaxMovieRating(settings: appSettings)
        return ParentalRatingGuard.isRestricted(ageRating: info?.parentsGuide?.ageRating, maxAllowed: effectiveMax)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Hero Backdrop + Poster
                ZStack(alignment: .bottomLeading) {
                    IOSArtworkImage(
                        url: info?.backdropURL ?? movie.backdrop ?? movie.artwork,
                        fallbackURLs: [movie.backdrop, movie.artwork, info?.artwork],
                        title: movie.name,
                        aspectRatio: 16 / 9
                    )
                    LinearGradient(colors: [.clear, Color(red: 0.04, green: 0.05, blue: 0.08)], startPoint: .center, endPoint: .bottom)
                    HStack(alignment: .bottom, spacing: 14) {
                        IOSArtworkImage(
                            url: movie.artwork ?? info?.artwork,
                            fallbackURLs: [info?.artwork, info?.backdropURL, movie.backdrop],
                            title: movie.name,
                            aspectRatio: 2 / 3
                        )
                            .frame(width: 92)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .shadow(radius: 8)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(info?.title ?? movie.name)
                                .font(.title3.bold())
                                .foregroundStyle(.white)
                            HStack(spacing: 8) {
                                if let year = info?.releaseYear { Text(year) }
                                if let country = info?.country, !country.isEmpty {
                                    Text(country).lineLimit(1)
                                }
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

                        Button {
                            userStore.toggleWatchLater(movie, in: .movies, playbackURLProvider: { item, sec in
                                store.playbackURL(for: item, section: sec, server: credentials.server, username: credentials.username, password: credentials.password)
                            })
                        } label: {
                            Label(isWatchLater ? t("In Watch Later") : t("Watch Later"), systemImage: isWatchLater ? "bookmark.fill" : "bookmark")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(isWatchLater ? theme.accent : .secondary)
                    }

                    let downloadedMovie = downloadManager.downloadedItem(section: .movies, itemID: movie.id)
                    let movieJob = downloadManager.activeJob(section: .movies, itemID: movie.id)
                    if let downloadedMovie {
                        Button(role: .destructive) {
                            downloadManager.deleteDownload(id: downloadedMovie.id)
                        } label: {
                            Label("\(t("Downloaded")) · \(downloadedMovie.formattedSize)", systemImage: "checkmark.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(.green)
                    } else if let movieJob {
                        HStack(spacing: 10) {
                            Button {
                                switch movieJob.state {
                                case .failed:
                                    downloadManager.retryDownload(id: movieJob.id)
                                case .paused:
                                    downloadManager.resumeDownload(id: movieJob.id)
                                case .downloading, .queued:
                                    downloadManager.pauseDownload(id: movieJob.id)
                                }
                            } label: {
                                let label: String = switch movieJob.state {
                                case .queued: "\(t("Queued")) · \(t("Pause"))"
                                case .downloading: "\(t("Pause")) · \(Int(movieJob.progress * 100))%"
                                case .paused: "\(t("Resume")) · \(Int(movieJob.progress * 100))%"
                                case .failed: "\(t("Download Failed")) · \(t("Retry"))"
                                }
                                Label(
                                    label,
                                    systemImage: movieJob.state == .paused ? "play.circle.fill" : "pause.circle.fill"
                                )
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .tint(movieJob.state == .paused ? .orange : theme.accent)

                            Button(role: .destructive) {
                                downloadManager.cancelDownload(id: movieJob.id)
                            } label: {
                                Image(systemName: "xmark")
                            }
                            .buttonStyle(.bordered)
                        }
                    } else {
                        Button {
                            let remote = store.playbackURL(for: movie, section: .movies, server: credentials.server, username: credentials.username, password: credentials.password)
                            downloadManager.enqueueDownload(section: .movies, item: movie, url: remote)
                        } label: {
                            Label(t("Download"), systemImage: "arrow.down.circle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(.secondary)
                    }

                    if let notice = downloadManager.statusNotice {
                        Text(t(notice))
                            .font(.caption)
                            .foregroundStyle(.orange)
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
                        let creditedPeople = InSightEngine.extractPeople(from: info)
                        if !creditedPeople.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Cast & Crew").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 8) {
                                        ForEach(creditedPeople) { person in
                                            Button {
                                                onSelectPerson(person)
                                            } label: {
                                                HStack(spacing: 6) {
                                                    Image(systemName: person.role == .director ? "megaphone.fill" : "person.fill")
                                                        .font(.caption2.weight(.bold))
                                                        .foregroundStyle(theme.accent)
                                                    Text(person.name)
                                                        .font(.caption.weight(.semibold))
                                                        .foregroundStyle(.white)
                                                }
                                                .padding(.horizontal, 12)
                                                .padding(.vertical, 7)
                                                .background(Color.white.opacity(0.09), in: Capsule())
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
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

                let relatedMovies = store.moreLikeThis(
                    for: movie,
                    section: .movies,
                    anchorInfo: info,
                    hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                    kidsMode: userStore.activeProfile.isKids,
                    tasteProfile: userStore.tasteProfile,
                    limit: 12
                )
                if !relatedMovies.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("More Like This")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal)
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 12) {
                                ForEach(relatedMovies) { related in
                                    let art = store.bestArtworkURLs(for: related, in: .movies)
                                    NavigationLink(value: IOSMovieRoute(movie: related, queue: relatedMovies)) {
                                        VStack(alignment: .leading, spacing: 5) {
                                            IOSArtworkImage(
                                                url: art.first,
                                                fallbackURLs: Array(art.dropFirst()),
                                                title: related.name,
                                                aspectRatio: 2 / 3
                                            )
                                            .frame(width: 112)
                                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                            Text(TopShelfEntry.cleanDisplayTitle(related.name))
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.white)
                                                .lineLimit(2)
                                                .frame(width: 112, alignment: .leading)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal)
                        }
                    }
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
    let downloadManager: DownloadManager
    let credentials: ProviderCredentials
    let appSettings: AppSettings
    let onPlayEpisode: (StreamItem, String, [StreamItem], Double?) -> Void
    var onSelectPerson: (InSightPerson) -> Void = { _ in }
    let onRequirePIN: (@escaping () -> Void) -> Void

    @State private var details: SeriesDetails?
    @State private var mediaInfo: MediaInfoDetails?
    @State private var selectedSeason: String = ""
    @State private var isLoading = true
    @State private var errorMessage: String?

    private func t(_ key: String) -> String { L10n.t(key, language: lang) }

    private var isFavourite: Bool { userStore.isFavourite(series, in: .series) }
    private var isWatchLater: Bool { userStore.isWatchLater(series, in: .series) }
    private var savedEntry: WatchHistoryEntry? { userStore.historyEntry(for: series.id, in: .series) }
    private var seasons: [String] { details?.seasons ?? [] }
    private var episodesInSeason: [StreamItem] { details?.episodes[selectedSeason] ?? [] }
    private var isRestricted: Bool {
        let effectiveMax = userStore.effectiveMaxMovieRating(settings: appSettings)
        return ParentalRatingGuard.isRestricted(ageRating: mediaInfo?.parentsGuide?.ageRating, maxAllowed: effectiveMax)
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
                        url: details?.info?.backdropURL ?? mediaInfo?.backdropURL ?? series.backdrop ?? series.artwork,
                        fallbackURLs: [mediaInfo?.backdropURL, series.backdrop, series.artwork, details?.info?.cover, mediaInfo?.artwork],
                        title: series.name,
                        aspectRatio: 16 / 9
                    )
                    LinearGradient(colors: [.clear, Color(red: 0.04, green: 0.05, blue: 0.08)], startPoint: .center, endPoint: .bottom)
                    HStack(alignment: .bottom, spacing: 14) {
                        IOSArtworkImage(
                            url: series.artwork ?? details?.info?.cover ?? mediaInfo?.artwork,
                            fallbackURLs: [details?.info?.cover, mediaInfo?.artwork, details?.info?.backdropURL],
                            title: series.name,
                            aspectRatio: 2 / 3
                        )
                            .frame(width: 92)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 6) {
                            Text(
                                mediaInfo?.title
                                    ?? MediaInfoParser.preferredDisplayTitle(
                                        providerName: details?.info?.name,
                                        originalName: details?.info?.originalName,
                                        catalogTitle: series.name
                                    )
                            )
                                .font(.title3.bold())
                                .foregroundStyle(.white)
                            HStack(spacing: 8) {
                                if let year = mediaInfo?.releaseYear { Text(year) }
                                if let country = details?.info?.country ?? mediaInfo?.country, !country.isEmpty {
                                    Text(country).lineLimit(1)
                                }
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

                    Button {
                        userStore.toggleWatchLater(series, in: .series, playbackURLProvider: { item, sec in
                            store.playbackURL(for: item, section: sec, server: credentials.server, username: credentials.username, password: credentials.password)
                        })
                    } label: {
                        Image(systemName: isWatchLater ? "bookmark.fill" : "bookmark")
                            .padding(.vertical, 10)
                            .padding(.horizontal, 6)
                    }
                    .buttonStyle(.bordered)
                    .tint(isWatchLater ? theme.accent : .secondary)
                    .accessibilityLabel(t(isWatchLater ? "Remove from Watch Later" : "Watch Later"))
                }
                .padding(.horizontal)

                if let plot = mediaInfo?.plot ?? details?.info?.plot, !plot.isEmpty {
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
                    VStack(spacing: 10) {
                        ForEach(0..<4, id: \.self) { _ in
                            OzShimmerCard(cornerRadius: 12)
                                .frame(height: 84)
                        }
                    }
                    .padding(.horizontal)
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

                    LazyVStack(spacing: 12) {
                        ForEach(Array(episodesInSeason.enumerated()), id: \.element.id) { epIdx, ep in
                            let isCurrentSaved = savedEntry?.episode?.id == ep.id
                            let isCompleted = isCurrentSaved && (savedEntry?.isCompleted == true)
                            let epDownloaded = downloadManager.downloadedItem(section: .series, itemID: ep.id)
                            let epJob = downloadManager.activeJob(section: .series, itemID: ep.id)
                            HStack(spacing: 10) {
                                Button {
                                    attemptPlay(ep, season: selectedSeason, queue: details?.allEpisodes ?? episodesInSeason, override: nil)
                                } label: {
                                    HStack(spacing: 12) {
                                        ZStack(alignment: .bottomLeading) {
                                            IOSArtworkImage(
                                                url: ep.artwork ?? series.backdrop ?? series.artwork,
                                                fallbackURLs: [series.backdrop, series.artwork],
                                                title: ep.name,
                                                aspectRatio: 16 / 9
                                            )
                                            .frame(width: 132)
                                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                                            LinearGradient(
                                                colors: [.clear, .black.opacity(0.65)],
                                                startPoint: .center,
                                                endPoint: .bottom
                                            )
                                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                                            VStack(alignment: .leading, spacing: 4) {
                                                HStack {
                                                    Text("E\(ep.episodeNumber ?? (epIdx + 1))")
                                                        .font(.system(size: 10, weight: .heavy))
                                                        .foregroundStyle(.white)
                                                        .padding(.horizontal, 6)
                                                        .padding(.vertical, 2)
                                                        .background(.black.opacity(0.75), in: Capsule())
                                                    Spacer()
                                                    if isCompleted {
                                                        Image(systemName: "checkmark.circle.fill")
                                                            .font(.caption)
                                                            .foregroundStyle(.green)
                                                    } else if epDownloaded != nil {
                                                        Image(systemName: "arrow.down.circle.fill")
                                                            .font(.caption)
                                                            .foregroundStyle(.green)
                                                    }
                                                }
                                                if isCurrentSaved, let prog = savedEntry?.progress, prog > 0.02, !isCompleted {
                                                    ProgressView(value: prog)
                                                        .tint(theme.accent)
                                                }
                                            }
                                            .padding(6)
                                        }
                                        .frame(width: 132, height: 74)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(ep.episodeTitle(fallbackNumber: epIdx + 1))
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.white)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                            if let epDownloaded {
                                                Text("\(t("Offline")) · \(epDownloaded.formattedSize)")
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundStyle(.green)
                                            } else if let epJob {
                                                let msg: String = switch epJob.state {
                                                case .queued: t("Queued")
                                                case .downloading: "\(t("Downloading")) \(Int(epJob.progress * 100))%"
                                                case .paused: "\(t("Paused")) · \(Int(epJob.progress * 100))%"
                                                case .failed: t("Download Failed")
                                                }
                                                Text(msg)
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundStyle(epJob.state == .paused ? .orange : theme.accent)
                                            } else if let secs = savedEntry?.resumeSeconds(forEpisodeID: ep.id), secs >= 10, !isCompleted {
                                                Text("\(t("Resume")) · \(PlaybackClock.format(secs))")
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundStyle(theme.accent)
                                            }
                                        }
                                        Spacer()
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Button {
                                    if let epDownloaded {
                                        downloadManager.deleteDownload(id: epDownloaded.id)
                                    } else if let epJob {
                                        switch epJob.state {
                                        case .failed:
                                            downloadManager.retryDownload(id: epJob.id)
                                        case .paused:
                                            downloadManager.resumeDownload(id: epJob.id)
                                        case .downloading, .queued:
                                            downloadManager.pauseDownload(id: epJob.id)
                                        }
                                    } else {
                                        let remote = store.playbackURL(for: ep, section: .series, server: credentials.server, username: credentials.username, password: credentials.password)
                                        downloadManager.enqueueDownload(
                                            section: .series,
                                            item: ep,
                                            parentSeries: series,
                                            seasonNumber: selectedSeason,
                                            url: remote
                                        )
                                    }
                                } label: {
                                    if epDownloaded != nil {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.title3)
                                            .foregroundStyle(.green)
                                    } else if let epJob {
                                        if case .downloading = epJob.state {
                                            ZStack {
                                                Circle().stroke(.white.opacity(0.2), lineWidth: 2.5)
                                                Circle()
                                                    .trim(from: 0, to: max(0.05, epJob.progress))
                                                    .stroke(theme.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                                                    .rotationEffect(.degrees(-90))
                                                Image(systemName: "pause.fill")
                                                    .font(.system(size: 8, weight: .bold))
                                                    .foregroundStyle(.white)
                                            }
                                            .frame(width: 24, height: 24)
                                        } else if epJob.state == .paused {
                                            Image(systemName: "play.circle.fill")
                                                .font(.title3)
                                                .foregroundStyle(.orange)
                                        } else {
                                            Image(systemName: "arrow.clockwise.circle")
                                                .font(.title3)
                                                .foregroundStyle(.orange)
                                        }
                                    } else {
                                        Image(systemName: "arrow.down.circle")
                                            .font(.title3)
                                            .foregroundStyle(.white.opacity(0.75))
                                    }
                                }
                                .buttonStyle(.plain)
                                .frame(width: 34, height: 34)
                            }
                            .padding(10)
                            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                        }
                    }
                    .padding(.horizontal)
                }

                let creditedPeople = InSightEngine.extractPeople(from: mediaInfo)
                if !creditedPeople.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Cast & Crew")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(creditedPeople) { person in
                                    Button {
                                        onSelectPerson(person)
                                    } label: {
                                        HStack(spacing: 6) {
                                            Image(systemName: person.role == .director ? "megaphone.fill" : "person.fill")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(theme.accent)
                                            Text(person.name)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.white)
                                        }
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(Color.white.opacity(0.09), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal)
                        }
                    }
                }

                let relatedSeries = store.moreLikeThis(
                    for: series,
                    section: .series,
                    anchorInfo: mediaInfo,
                    hiddenCategoryKeys: userStore.hiddenCategoryKeys,
                    kidsMode: userStore.activeProfile.isKids,
                    tasteProfile: userStore.tasteProfile,
                    limit: 12
                )
                if !relatedSeries.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("More Like This")
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal)
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 12) {
                                ForEach(relatedSeries) { related in
                                    let art = store.bestArtworkURLs(for: related, in: .series)
                                    NavigationLink(value: IOSSeriesRoute(series: related)) {
                                        VStack(alignment: .leading, spacing: 5) {
                                            IOSArtworkImage(
                                                url: art.first,
                                                fallbackURLs: Array(art.dropFirst()),
                                                title: related.name,
                                                aspectRatio: 2 / 3
                                            )
                                            .frame(width: 112)
                                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                            Text(TopShelfEntry.cleanDisplayTitle(related.name))
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(.white)
                                                .lineLimit(2)
                                                .frame(width: 112, alignment: .leading)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal)
                        }
                    }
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
                userStore.acknowledgeSeriesEpisodes(seriesID: series.id, latestCount: loaded.allEpisodes.count)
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

    @State private var sourceType: ProviderSourceType
    @State private var server: String
    @State private var username: String
    @State private var password: String
    @State private var xmltvURL: String
    @State private var epgOffsetMinutes: Int
    @State private var syncWithICloud: Bool
    @State private var savedProviders: [SavedProviderProfile] = []
    @State private var importStatus: String?
    @State private var showM3UFileImporter = false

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
        _sourceType = State(initialValue: initialCredentials.isM3U ? .m3u : .xtream)
        _server = State(initialValue: initialCredentials.server)
        _username = State(initialValue: initialCredentials.username)
        _password = State(initialValue: initialCredentials.password)
        _xmltvURL = State(initialValue: initialCredentials.xmltvURL)
        _epgOffsetMinutes = State(initialValue: initialCredentials.epgOffsetMinutes)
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
                                sourceType = profile.credentials.isM3U ? .m3u : .xtream
                                server = profile.credentials.server
                                username = profile.credentials.username
                                password = profile.credentials.password
                                xmltvURL = profile.credentials.xmltvURL
                                epgOffsetMinutes = profile.credentials.epgOffsetMinutes
                                onSave(profile.credentials, syncWithICloud)
                                dismiss()
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(profile.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                        Text(profile.credentials.isM3U ? "M3U Playlist" : profile.credentials.username)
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
                                    sourceType = imported.isM3U ? .m3u : .xtream
                                    server = imported.server
                                    username = imported.username
                                    password = imported.password
                                    xmltvURL = imported.xmltvURL
                                    epgOffsetMinutes = imported.epgOffsetMinutes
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

                Section(t("Provider Type")) {
                    Picker(t("Provider Type"), selection: $sourceType) {
                        Text("Xtream Codes").tag(ProviderSourceType.xtream)
                        Text("M3U / M3U8 Playlist").tag(ProviderSourceType.m3u)
                    }
                    .pickerStyle(.segmented)
                }

                if sourceType == .xtream {
                    Section(t("Xtream Provider")) {
                        TextField("http://server:port", text: $server)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        TextField(t("Username"), text: $username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        SecureField(t("Password"), text: $password)
                        TextField(t("Optional XMLTV EPG URL (.xml / .xml.gz)"), text: $xmltvURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        Picker("EPG Time Shift", selection: $epgOffsetMinutes) {
                            ForEach(EPGOffsetFormatter.standardMinuteOptions, id: \.self) { mins in
                                Text(EPGOffsetFormatter.label(forMinutes: mins)).tag(mins)
                            }
                        }
                    }
                } else {
                    Section(t("M3U / M3U8 Playlist")) {
                        TextField("https://example.com/playlist.m3u", text: $server)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        TextField(t("Optional XMLTV EPG URL (.xml / .xml.gz)"), text: $xmltvURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                        Picker("EPG Time Shift", selection: $epgOffsetMinutes) {
                            ForEach(EPGOffsetFormatter.standardMinuteOptions, id: \.self) { mins in
                                Text(EPGOffsetFormatter.label(forMinutes: mins)).tag(mins)
                            }
                        }
                        Button {
                            showM3UFileImporter = true
                        } label: {
                            Label(t("Import Local .m3u / .m3u8 File"), systemImage: "doc.badge.plus")
                                .foregroundStyle(theme.accent)
                        }
                    }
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
                        let creds = ProviderCredentials(
                            server: server,
                            username: sourceType == .m3u ? "" : username,
                            password: sourceType == .m3u ? "" : password,
                            sourceType: sourceType,
                            xmltvURL: xmltvURL,
                            epgOffsetMinutes: epgOffsetMinutes
                        ).normalized
                        onSave(creds, syncWithICloud)
                        dismiss()
                    }
                    .disabled(
                        sourceType == .m3u
                            ? server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            : (server.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                               || username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                               || password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    )
                }
            }
            .fileImporter(
                isPresented: $showM3UFileImporter,
                allowedContentTypes: [UTType.m3uPlaylist, UTType.plainText, UTType.data],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let picked = urls.first {
                    let accessed = picked.startAccessingSecurityScopedResource()
                    defer { if accessed { picked.stopAccessingSecurityScopedResource() } }
                    if let docs = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
                        let dir = docs.appendingPathComponent("OzOTV", isDirectory: true)
                        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                        let dest = dir.appendingPathComponent("imported-\(picked.lastPathComponent)")
                        try? FileManager.default.removeItem(at: dest)
                        if (try? FileManager.default.copyItem(at: picked, to: dest)) != nil {
                            sourceType = .m3u
                            server = dest.absoluteString
                            importStatus = "Loaded local file: \(picked.lastPathComponent)"
                        } else {
                            importStatus = "Could not import playlist file."
                        }
                    }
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
    let store: IPTVStore
    let credentials: ProviderCredentials
    let preferredLanguages: [String]
    let isRefreshingLibrary: Bool
    let lastLibrarySyncDate: Date?
    let hiddenCategoriesCount: Int
    let watchHistoryCount: Int
    let hasTasteProfile: Bool
    let tasteSummary: String
    let dismissedRecsCount: Int
    let onEditProvider: () -> Void
    var onUpdateGlobalEPGOffset: (Int) -> Void = { _ in }
    let onManageProfiles: () -> Void
    let onConfigureTaste: () -> Void
    let onResetDismissedRecs: () -> Void
    let onSignOutProvider: () -> Void
    let onConfigurePIN: () -> Void
    let onRefreshLibrary: () async -> Void
    let onUnhideAllCategories: () -> Void
    var onOpenWatchHistory: (() -> Void)? = nil
    let onClearWatchHistory: () -> Void
    var activeProfileName: String = "Main"
    var lanSync: NearbyProviderSync? = nil
    var onSyncDevicesNow: () async -> Void = {}
    var onSetupAppleTV: (NearbyProviderSync.Peer, String) async -> Bool = { _, _ in false }

    @State private var showAdvanced = false
    @State private var showTraktSheet = false
    @State private var showEPGPacksSheet = false
    @State private var setupTargetPeer: NearbyProviderSync.Peer? = nil
    @State private var setupCodeInput: String = ""
    @State private var isSendingSetup: Bool = false
    @State private var setupFeedbackMessage: String? = nil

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

                let realLiveTotal = store.realLiveChannelCount > 0 ? store.realLiveChannelCount : (store.items[.live]?.count ?? 0)
                let epgMatched = store.linkedEPGChannelByStreamID.count
                Button {
                    showEPGPacksSheet = true
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Smart EPG & Regional Packs")
                                .foregroundStyle(.primary)
                            Text(store.activeEPGPackNames.isEmpty
                                 ? "Auto-matched regional XMLTV & iCloud sync"
                                 : store.activeEPGPackNames.prefix(3).joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer()
                        Text(store.isLoadingXMLTV ? "Syncing…" : "\(epgMatched)/\(realLiveTotal)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(theme.accent)
                    }
                }

                Picker(
                    "Global EPG Time Shift",
                    selection: Binding(
                        get: { credentials.epgOffsetMinutes },
                        set: { onUpdateGlobalEPGOffset($0) }
                    )
                ) {
                    ForEach(EPGOffsetFormatter.standardMinuteOptions, id: \.self) { mins in
                        Text(EPGOffsetFormatter.label(forMinutes: mins)).tag(mins)
                    }
                }

                if credentials.isComplete {
                    Button(t("Sign Out"), role: .destructive, action: onSignOutProvider)
                }
            }

            // 2. Everyday Playback Essentials
            Section {
                Toggle(t("Show Smart Recommendations"), isOn: $settings.showSmartRecommendations)
                if settings.showSmartRecommendations {
                    Button(action: onConfigureTaste) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t("Taste & Recommendations"))
                                Text(tasteSummary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            Spacer()
                            Text(t(hasTasteProfile ? "Update Preferences" : "Set Up"))
                                .foregroundStyle(theme.accent)
                        }
                    }
                    .foregroundStyle(.primary)
                }

                Picker(t("Preferred Audio Language"), selection: $settings.preferredAudioLanguage) {
                    Text(t("System Default")).tag("system")
                    Text(t("English")).tag("en")
                    Text(t("Arabic")).tag("ar")
                    Text("Français").tag("fr")
                    Text("Español").tag("es")
                    Text("Deutsch").tag("de")
                    Text("Türkçe").tag("tr")
                }
                Picker(t("Preferred Subtitle Language"), selection: $settings.preferredSubtitleLanguage) {
                    Text(t("Off")).tag("off")
                    Text(t("System Default")).tag("system")
                    Text(t("English")).tag("en")
                    Text(t("Arabic")).tag("ar")
                    Text("Français").tag("fr")
                    Text("Español").tag("es")
                    Text("Deutsch").tag("de")
                    Text("Türkçe").tag("tr")
                }
                Toggle(t("Remember Track Languages"), isOn: $settings.rememberTrackLanguages)
                Picker(t("Subtitle Size"), selection: $settings.subtitleSize) {
                    Text(t("Small")).tag("small")
                    Text(t("Medium")).tag("medium")
                    Text(t("Large")).tag("large")
                }
                Picker(t("Subtitle Color"), selection: $settings.subtitleColor) {
                    Text(t("White")).tag("white")
                    Text(t("Yellow")).tag("yellow")
                    Text(t("Cyan")).tag("cyan")
                    Text(t("Green")).tag("green")
                }
                Picker(t("Subtitle Background"), selection: $settings.subtitleBackgroundOpacity) {
                    Text(t("None")).tag(0)
                    Text("50%").tag(128)
                    Text("80%").tag(204)
                }
                Picker(t("Default Playback Speed"), selection: $settings.defaultPlaybackSpeed) {
                    Text("0.75×").tag(0.75)
                    Text("1×").tag(1.0)
                    Text("1.25×").tag(1.25)
                    Text("1.5×").tag(1.5)
                    Text("2×").tag(2.0)
                }
                Picker(t("Low Data Mode"), selection: $settings.lowDataMode) {
                    Text(t("Off")).tag("off")
                    Text(t("Auto (Cellular / System)")).tag("cellular")
                    Text(t("Always On")).tag("on")
                }
                Toggle(t("Download Over Cellular"), isOn: $settings.downloadOverCellular)
                Toggle(t("Auto-Play Next Episode"), isOn: $settings.autoPlayNextEpisode)
            } header: {
                Text(t("PLAYBACK"))
            } footer: {
                Text(t("Downloads use Wi-Fi only unless cellular downloads are enabled."))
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

            // 4. Profiles & Parental Controls
            Section(t("PROFILES & PARENTAL CONTROLS")) {
                Button(action: onManageProfiles) {
                    HStack {
                        Label(t("Profiles & Kids Mode"), systemImage: "person.2.fill")
                        Spacer()
                        Text(activeProfileName).foregroundStyle(.secondary)
                    }
                }
                .foregroundStyle(.primary)

                Toggle(t("Ask Who's Watching on Launch"), isOn: $settings.showProfilePickerOnLaunch)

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
                    Toggle(t("Stream Diagnostics by Default"), isOn: $settings.showStreamStats)
                    Picker(t("Broadcast Deinterlace"), selection: $settings.deinterlaceMode) {
                        Text(t("Auto")).tag("auto")
                        Text(t("Off")).tag("off")
                        Text(t("On (Yadif 2x)")).tag("on")
                    }
                    Toggle(t("Audio Loudness Normalization"), isOn: $settings.audioNormalization)
                    Stepper(value: $settings.audioBoostPercent, in: 100...200, step: 25) {
                        HStack {
                            Text(t("Default Audio Boost"))
                            Spacer()
                            Text("\(settings.audioBoostPercent)%").foregroundStyle(.secondary)
                        }
                    }
                    Button {
                        showTraktSheet = true
                    } label: {
                        HStack {
                            Label("Trakt.tv Sync", systemImage: "arrow.triangle.2.circlepath")
                            Spacer()
                            Text(TraktConfigStore.load().isReady ? t("Connected") : t("Off"))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(.primary)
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

                    if let onOpenWatchHistory {
                        Button {
                            onOpenWatchHistory()
                        } label: {
                            HStack {
                                Label(t("Watch History"), systemImage: "clock.arrow.circlepath")
                                Spacer()
                                Text(watchHistoryCount > 0 ? "\(watchHistoryCount)" : t("Empty"))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .foregroundStyle(.primary)
                    }

                    Button(role: .destructive) {
                        onClearWatchHistory()
                    } label: {
                        HStack {
                            Text(t("Clear Watch History"))
                            Spacer()
                            Text(watchHistoryCount > 0 ? "\(watchHistoryCount)" : t("Empty"))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .disabled(watchHistoryCount == 0)

                    if dismissedRecsCount > 0 {
                        Button(role: .destructive) {
                            onResetDismissedRecs()
                        } label: {
                            HStack {
                                Text(t("Reset Not Interested"))
                                Spacer()
                                Text("\(dismissedRecsCount)").foregroundStyle(.secondary)
                            }
                        }
                    }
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

            // 5b. Sync & Devices (iPhone Middleman, Wi-Fi & iCloud)
            if let lanSync {
                Section {
                    Button {
                        Task { await onSyncDevicesNow() }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(t("Sync Profiles & Settings Now"))
                                    .foregroundStyle(.primary)
                                if let summary = lanSync.lastSyncSummary, !summary.isEmpty {
                                    Text(summary)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                } else if let last = lanSync.lastSyncedAt {
                                    let rel = RelativeDateTimeFormatter().localizedString(for: last, relativeTo: .now)
                                    let who = lanSync.lastSyncedPeerName.map { " · \($0)" } ?? ""
                                    Text("Last synced \(rel)\(who)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                } else {
                                    Text(t("Syncs profiles, taste, watched history & settings with nearby Apple TVs & iCloud"))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if lanSync.isSyncing {
                                ProgressView()
                            } else {
                                Text(t("Sync Now")).foregroundStyle(theme.accent)
                            }
                        }
                    }
                    .disabled(lanSync.isSyncing || !credentials.isComplete)

                    Picker(t("Device Sync Frequency"), selection: $settings.deviceSyncIntervalMinutes) {
                        Text(t("Every 15 Min")).tag(15)
                        Text(t("Hourly")).tag(60)
                        Text(t("Every Launch")).tag(0)
                        Text(t("Manual Only")).tag(-1)
                    }

                    if !lanSync.companionTVPeers.isEmpty && credentials.isComplete {
                        ForEach(lanSync.companionTVPeers) { peer in
                            let status = lanSync.remotePeerStatus[peer.name]
                            let needsSetup = status?.needsInitialSetup == true
                            Button {
                                setupCodeInput = ""
                                setupFeedbackMessage = nil
                                setupTargetPeer = peer
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "appletv.fill")
                                        .foregroundStyle(needsSetup ? theme.accent : .secondary)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(peer.name)
                                            .foregroundStyle(.primary)
                                        Text(needsSetup
                                             ? "Ready for initial setup · Tap to send account & profiles"
                                             : "Online on Wi-Fi · Tap to push account & profiles with code")
                                            .font(.caption)
                                            .foregroundStyle(needsSetup ? theme.accent : .secondary)
                                    }
                                    Spacer()
                                    Text(needsSetup ? "Set Up" : "Push")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(needsSetup ? .black : theme.accent)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(needsSetup ? theme.accent : theme.accent.opacity(0.14), in: Capsule())
                                }
                            }
                        }
                    }

                    if let setupFeedbackMessage {
                        Text(setupFeedbackMessage)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.accent)
                    }
                } header: {
                    Text(t("SYNC & DEVICES"))
                } footer: {
                    Text("Your iPhone carries changes across Apple TVs automatically on home Wi-Fi (and via iCloud when signed in).")
                }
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
        .sheet(isPresented: $showTraktSheet) {
            TraktSettingsSheet()
        }
        .sheet(isPresented: $showEPGPacksSheet) {
            EPGRegionalPacksSheet(
                store: store,
                credentials: credentials,
                preferredLanguages: preferredLanguages
            )
            .environment(\.appLanguage, lang)
            .environment(\.ozTheme, theme)
        }
        .alert(
            "Set Up \(setupTargetPeer?.name ?? "Apple TV")",
            isPresented: Binding(
                get: { setupTargetPeer != nil },
                set: { if !$0 { setupTargetPeer = nil; setupCodeInput = "" } }
            )
        ) {
            TextField("4-digit code shown on TV", text: $setupCodeInput)
                .keyboardType(.numberPad)
            Button("Send Account & Profiles") {
                guard let peer = setupTargetPeer else { return }
                let code = setupCodeInput.trimmingCharacters(in: .whitespacesAndNewlines)
                setupTargetPeer = nil
                isSendingSetup = true
                Task {
                    let ok = await onSetupAppleTV(peer, code)
                    isSendingSetup = false
                    setupFeedbackMessage = ok
                        ? "Sent provider, profiles & settings to \(peer.name)."
                        : "Could not set up \(peer.name). Check the 4-digit code shown on the TV."
                }
            }
            .disabled(setupCodeInput.trimmingCharacters(in: .whitespacesAndNewlines).count < 4 || isSendingSetup)
            Button(t("Cancel"), role: .cancel) {
                setupTargetPeer = nil
                setupCodeInput = ""
            }
        } message: {
            Text("Enter the 4-digit setup code displayed on \(setupTargetPeer?.name ?? "your Apple TV")'s Provider Setup screen to transfer your provider account, profiles, tastes, watch history, and settings.")
        }
    }
}

// MARK: - Downloads Sheet (Offline Playback Manager)

struct IOSDownloadsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var lang
    @Environment(\.ozTheme) private var theme

    let downloadManager: DownloadManager
    let onPlay: (DownloadedMediaItem) -> Void

    private func t(_ key: String) -> String { L10n.t(key, language: lang) }

    var body: some View {
        NavigationStack {
            Group {
                if !downloadManager.hasAnyItems {
                    ContentUnavailableView(
                        t("No downloads yet"),
                        systemImage: "arrow.down.circle",
                        description: Text(t("Download movies or episodes from their details screen to watch offline."))
                    )
                } else {
                    List {
                        if !downloadManager.activeJobs.isEmpty {
                            Section(t("Downloading")) {
                                ForEach(downloadManager.activeJobs) { job in
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Text(job.displayTitle)
                                                .font(.subheadline.weight(.semibold))
                                                .lineLimit(1)
                                            Spacer()
                                            if job.state == .downloading || job.state == .queued {
                                                Button(t("Pause")) {
                                                    downloadManager.pauseDownload(id: job.id)
                                                }
                                                .font(.caption.weight(.bold))
                                            } else if job.state == .paused {
                                                Button(t("Resume")) {
                                                    downloadManager.resumeDownload(id: job.id)
                                                }
                                                .font(.caption.weight(.bold))
                                            } else if case .failed = job.state {
                                                Button(t("Retry")) {
                                                    downloadManager.retryDownload(id: job.id)
                                                }
                                                .font(.caption.weight(.bold))
                                            }
                                            Button(t("Cancel"), role: .destructive) {
                                                downloadManager.cancelDownload(id: job.id)
                                            }
                                            .font(.caption.weight(.semibold))
                                        }
                                        switch job.state {
                                        case .queued:
                                            Text(t("Queued")).font(.caption).foregroundStyle(.secondary)
                                        case .downloading:
                                            if !downloadManager.allowsCellularDownloads && job.bytesWritten == 0 && job.progress == 0 {
                                                Text(t("Waiting for Wi-Fi…"))
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                            }
                                            ProgressView(value: job.progress)
                                                .tint(theme.accent)
                                            HStack {
                                                Text("\(Int(job.progress * 100))%")
                                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                                    .foregroundStyle(theme.accent)
                                                if !job.formattedTransferStats.isEmpty {
                                                    Text("· \(job.formattedTransferStats)")
                                                        .font(.caption2.monospacedDigit())
                                                        .foregroundStyle(.secondary)
                                                }
                                            }
                                        case .paused:
                                            ProgressView(value: job.progress)
                                                .tint(.orange)
                                            HStack {
                                                Text("\(t("Paused")) · \(Int(job.progress * 100))%")
                                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                                    .foregroundStyle(.orange)
                                                if !job.formattedTransferStats.isEmpty {
                                                    Text("· \(job.formattedTransferStats)")
                                                        .font(.caption2.monospacedDigit())
                                                        .foregroundStyle(.secondary)
                                                }
                                            }
                                        case .failed(let err):
                                            Text("\(t("Download Failed")): \(err)")
                                                .font(.caption)
                                                .foregroundStyle(.orange)
                                        }
                                    }
                                    .padding(.vertical, 2)
                                }
                            }
                        }

                        if !downloadManager.downloads.isEmpty {
                            let grouped = DownloadGroupHelper.group(downloadManager.downloads)

                            Section {
                                HStack {
                                    Label(t("Offline Storage"), systemImage: "internaldrive")
                                        .font(.subheadline.weight(.semibold))
                                    Spacer()
                                    Text("\(downloadManager.downloads.count) · \(downloadManager.formattedTotalStorage)")
                                        .font(.subheadline.weight(.bold).monospacedDigit())
                                        .foregroundStyle(theme.accent)
                                }
                            }

                            if !grouped.movies.isEmpty {
                                Section(t("Movies")) {
                                    ForEach(grouped.movies) { entry in
                                        downloadRow(entry, fallbackArtwork: entry.item.artwork, subtitleOverride: nil)
                                    }
                                }
                            }

                            ForEach(grouped.seriesGroups) { seriesGroup in
                                Section {
                                    ForEach(seriesGroup.episodes) { entry in
                                        let epLabel = entry.seasonNumber.map { "S\($0) · \(entry.item.episodeTitle())" } ?? entry.item.episodeTitle()
                                        downloadRow(entry, fallbackArtwork: seriesGroup.artwork, subtitleOverride: epLabel)
                                    }
                                } header: {
                                    HStack {
                                        Text("\(seriesGroup.title) (\(seriesGroup.episodes.count) · \(seriesGroup.formattedSize))")
                                            .lineLimit(1)
                                        Spacer()
                                        Button(t("Remove Series"), role: .destructive) {
                                            for ep in seriesGroup.episodes {
                                                downloadManager.deleteDownload(id: ep.id)
                                            }
                                        }
                                        .font(.caption.weight(.semibold))
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(t("Downloads"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if downloadManager.hasAnyItems {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(t("Delete All Downloads"), role: .destructive) {
                            downloadManager.deleteAllDownloads()
                        }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(t("Done")) { dismiss() }
                }
            }
        }
    }

    private func downloadRow(_ entry: DownloadedMediaItem, fallbackArtwork: URL?, subtitleOverride: String?) -> some View {
        Button {
            dismiss()
            onPlay(entry)
        } label: {
            HStack(spacing: 12) {
                IOSArtworkImage(
                    url: downloadManager.localArtworkURL(for: entry) ?? entry.item.artwork ?? fallbackArtwork,
                    fallbackURLs: [entry.item.artwork, fallbackArtwork],
                    title: subtitleOverride ?? entry.displayTitle,
                    aspectRatio: 2 / 3
                )
                .frame(width: 48)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))

                VStack(alignment: .leading, spacing: 3) {
                    Text(subtitleOverride ?? entry.displayTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    Text("\(t("Offline")) · \(entry.formattedSize)")
                        .font(.caption)
                        .foregroundStyle(.green)
                }
                Spacer()
                Image(systemName: "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(theme.accent)
            }
        }
        .swipeActions {
            Button(role: .destructive) {
                downloadManager.deleteDownload(id: entry.id)
            } label: {
                Label(t("Delete Download"), systemImage: "trash")
            }
        }
    }
}

// MARK: - Per-Profile Taste Studio Wizard (iPhone & iPad)

struct IOSTasteOnboardingSheet: View {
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
        profileName: String = "Main",
        isKidsProfile: Bool = false,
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

    private func toggleValue(_ value: String, in array: inout [String]) {
        if let idx = array.firstIndex(of: value) {
            array.remove(at: idx)
        } else {
            array.append(value)
        }
    }

    private func cycleGenre(_ id: String) {
        if draft.genres.contains(id) {
            draft.genres.removeAll { $0 == id }
            if !draft.excludedGenres.contains(id) { draft.excludedGenres.append(id) }
        } else if draft.excludedGenres.contains(id) {
            draft.excludedGenres.removeAll { $0 == id }
        } else {
            draft.genres.append(id)
        }
    }

    private func cycleStudio(_ key: String) {
        if draft.boostedCategoryKeys.contains(key) {
            draft.boostedCategoryKeys.removeAll { $0 == key }
            if !draft.excludedCategoryKeys.contains(key) { draft.excludedCategoryKeys.append(key) }
        } else if draft.excludedCategoryKeys.contains(key) {
            draft.excludedCategoryKeys.removeAll { $0 == key }
        } else {
            draft.boostedCategoryKeys.append(key)
        }
    }

    private func cycleCalibration(_ rec: RecommendationItem) {
        let entryID = rec.id
        if draft.lovedItemIDs.contains(entryID) {
            draft.lovedItemIDs.removeAll { $0 == entryID }
            draft.seedItemIDs.removeAll { $0 == entryID }
            if !draft.dislikedItemIDs.contains(entryID) { draft.dislikedItemIDs.append(entryID) }
            if !draft.dismissedItemIDs.contains(entryID) { draft.dismissedItemIDs.append(entryID) }
        } else if draft.dislikedItemIDs.contains(entryID) {
            draft.dislikedItemIDs.removeAll { $0 == entryID }
            draft.dismissedItemIDs.removeAll { $0 == entryID }
        } else {
            draft.lovedItemIDs.append(entryID)
            if !draft.seedItemIDs.contains(entryID) { draft.seedItemIDs.append(entryID) }
            draft.dislikedItemIDs.removeAll { $0 == entryID }
            draft.dismissedItemIDs.removeAll { $0 == entryID }
        }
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
                withAnimation { step = 5 }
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

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    ForEach(1...totalSteps, id: \.self) { idx in
                        Capsule()
                            .fill(idx <= step ? (isKidsProfile ? Color.orange : theme.accent) : Color.white.opacity(0.16))
                            .frame(height: 4)
                    }
                }
                .padding(.horizontal)
                .padding(.top, 8)

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        HStack {
                            Text("\(step) / \(totalSteps)")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(isKidsProfile ? .orange : theme.accent)
                            Spacer()
                            Label(
                                isKidsProfile ? "\(t("Kids")) · \(profileName)" : profileName,
                                systemImage: isKidsProfile ? "figure.and.child.holdinghands" : "person.crop.circle.fill"
                            )
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(isKidsProfile ? Color.orange : theme.accent, in: Capsule())
                        }

                        if isKidsProfile {
                            switch step {
                            case 1: stepKidsAgeAndLanguage
                            default: stepKidsWorlds
                            }
                        } else {
                            switch step {
                            case 1: stepLanguagesAndFormat
                            case 2: stepGenresThreeState
                            case 3: stepQualityEraMood
                            case 4: stepProviderStudiosAndSports
                            default: stepCalibrateTitles
                            }
                        }
                    }
                    .padding()
                }

                Divider()

                HStack(spacing: 12) {
                    if step > 1 {
                        Button(t("Back")) {
                            if !isKidsProfile && step == 5 && calibrationRoundIndex > 0 {
                                withAnimation {
                                    calibrationRoundIndex -= 1
                                }
                            } else {
                                withAnimation { step -= 1 }
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                    Spacer()
                    if step < totalSteps {
                        Button(t("Next")) {
                            if !isKidsProfile && step == 3 {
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
                                    withAnimation { step = 4 }
                                }
                            } else if !isKidsProfile && step == 4 {
                                calibrationRounds = []
                                calibrationRoundIndex = 0
                                calibrationTouchupNote = nil
                                loadCalibrationRound(number: 1)
                            } else {
                                withAnimation { step += 1 }
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(theme.accent)
                        .foregroundStyle(.black)
                    } else if !isKidsProfile && step == 5 {
                        if calibrationRoundIndex + 1 < totalCalibrationRounds {
                            Button(t("Skip & Approve")) {
                                finishAndSave()
                            }
                            .buttonStyle(.bordered)
                            .disabled(isLoadingCalibrationRound)
                        }
                        Button(t(calibrationRoundIndex + 1 < totalCalibrationRounds ? "Next Mix" : "Approve & Finish")) {
                            advanceCalibrationRound()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(theme.accent)
                        .foregroundStyle(.black)
                        .disabled(isLoadingCalibrationRound)
                    } else {
                        Button(t("Finish")) {
                            finishAndSave()
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(theme.accent)
                        .foregroundStyle(.black)
                    }
                }
                .padding()
            }
            .navigationTitle(t("Personalize OzOTV"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("Cancel")) { dismiss() }
                }
                if step > 1 || draft.hasCompletedOnboarding {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(t("Save & Close")) { finishAndSave() }
                    }
                }
            }
        }
    }

    private var stepLanguagesAndFormat: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(t("Content Languages")).font(.title3.bold())
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
                ForEach(RecommendationEngine.languageOptions) { opt in
                    let selected = draft.contentLanguages.contains(opt.id)
                    Button {
                        toggleValue(opt.id, in: &draft.contentLanguages)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            Text(t(opt.titleKey)).lineLimit(1)
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .padding(.horizontal, 10)
                        .background(selected ? theme.accent : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(selected ? .black : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(t("Countries & Regions")).font(.headline)
                Text(t("Optional · prioritizes matching countries & hides others when tagged"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
                    ForEach(RecommendationEngine.countryOptions) { opt in
                        let selected = draft.preferredCountries.contains(opt.id)
                        Button {
                            toggleValue(opt.id, in: &draft.preferredCountries)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: selected ? "checkmark.circle.fill" : "mappin.and.ellipse")
                                Text(t(opt.titleKey)).lineLimit(1)
                            }
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .padding(.horizontal, 10)
                            .background(selected ? theme.accent : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .foregroundStyle(selected ? .black : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(t("Movies vs. TV Series")).font(.headline)
                Picker(t("Movies vs. TV Series"), selection: $draft.contentMix) {
                    Text(t("Balanced")).tag("balanced")
                    Text(t("Mostly Movies")).tag("movies")
                    Text(t("Mostly Series")).tag("series")
                }
                .pickerStyle(.segmented)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(t("Audio & Subtitles Style")).font(.headline)
                Picker(t("Audio & Subtitles Style"), selection: $draft.dubSubPreference) {
                    Text(t("No Preference")).tag("any")
                    Text(t("Subtitled")).tag("subtitled")
                    Text(t("Dubbed")).tag("dubbed")
                }
                .pickerStyle(.segmented)
            }
        }
    }

    private var stepGenresThreeState: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t("Love It or Never Show")).font(.title3.bold())
            Text(t("Tap once to Love ❤️ · Tap again to Never Show 🚫 · Tap a third time to reset"))
                .font(.caption)
                .foregroundStyle(.secondary)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 10)], spacing: 10) {
                ForEach(RecommendationEngine.genreOptions) { opt in
                    let isLoved = draft.genres.contains(opt.id)
                    let isBlocked = draft.excludedGenres.contains(opt.id)
                    Button {
                        cycleGenre(opt.id)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isLoved ? "heart.fill" : (isBlocked ? "nosign" : opt.icon))
                            Text(t(opt.titleKey)).lineLimit(1)
                        }
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .padding(.horizontal, 10)
                        .background(
                            isLoved ? theme.accent : (isBlocked ? Color.red.opacity(0.24) : Color.white.opacity(0.08)),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(isBlocked ? Color.red.opacity(0.75) : .clear, lineWidth: 1.5)
                        )
                        .foregroundStyle(isLoved ? .black : (isBlocked ? .red : .primary))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var stepQualityEraMood: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text(t("Minimum IMDb Rating")).font(.headline)
                Picker(t("Minimum IMDb Rating"), selection: $draft.minRating) {
                    Text(t("Anything")).tag(0.0)
                    Text(t("★ 6.5+ Solid")).tag(6.5)
                    Text(t("★ 7.5+ Acclaimed")).tag(7.5)
                }
                .pickerStyle(.segmented)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(t("Release Era")).font(.headline)
                Picker(t("Release Era"), selection: Binding(
                    get: { draft.preferredEra },
                    set: {
                        draft.preferredEra = $0
                        draft.recency = ($0 == "recent") ? "new" : "all"
                    }
                )) {
                    Text(t("All Eras")).tag("all")
                    Text(t("2021+ Latest")).tag("recent")
                    Text(t("2010s+")).tag("modern")
                    Text(t("Classics")).tag("classics")
                }
                .pickerStyle(.segmented)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text(t("Mood & Vibe")).font(.headline)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 155), spacing: 10)], spacing: 10) {
                    ForEach(RecommendationEngine.moodOptions) { opt in
                        let selected = draft.moods.contains(opt.id)
                        Button {
                            toggleValue(opt.id, in: &draft.moods)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: selected ? "checkmark.circle.fill" : opt.icon)
                                Text(t(opt.titleKey)).lineLimit(1)
                            }
                            .font(.footnote.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .padding(.horizontal, 10)
                            .background(selected ? theme.accent : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .foregroundStyle(selected ? .black : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var stepProviderStudiosAndSports: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !studioBuckets.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(t("Your Provider's Top Studios & Categories")).font(.headline)
                    Text(t("Tap once to Boost ⭐ · Tap again to Mute 🚫"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                        ForEach(studioBuckets.prefix(12)) { bucket in
                            let isBoosted = draft.boostedCategoryKeys.contains(bucket.key)
                            let isMuted = draft.excludedCategoryKeys.contains(bucket.key)
                            Button {
                                cycleStudio(bucket.key)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: isBoosted ? "star.fill" : (isMuted ? "nosign" : bucket.section.icon))
                                    Text(bucket.category.name).lineLimit(1)
                                }
                                .font(.caption.weight(.semibold))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 10)
                                .padding(.horizontal, 10)
                                .background(
                                    isBoosted ? theme.accent : (isMuted ? Color.red.opacity(0.24) : Color.white.opacity(0.08)),
                                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                )
                                .foregroundStyle(isBoosted ? .black : (isMuted ? .red : .primary))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text(t("Sports Interests")).font(.headline)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 10)], spacing: 10) {
                    ForEach(RecommendationEngine.sportOptions) { opt in
                        let selected = draft.sports.contains(opt.id)
                        Button {
                            toggleValue(opt.id, in: &draft.sports)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: selected ? "checkmark.circle.fill" : opt.icon)
                                Text(t(opt.titleKey)).lineLimit(1)
                            }
                            .font(.footnote.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .padding(.horizontal, 10)
                            .background(selected ? theme.accent : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .foregroundStyle(selected ? .black : .primary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var stepCalibrateTitles: some View {
        let round = currentCalibrationRound
        let roundItems = round?.items ?? []
        return VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(t(round?.title ?? "Calibrate Your Taste")).font(.title3.bold())
                    Text("Round \(round?.index ?? 1)/\(totalCalibrationRounds)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(theme.accent, in: Capsule())
                }
                Text("\(t(round?.subtitle ?? "Check if these match your taste")) · \(t("❤️ Love · 👎 Not for Me · Skip = Approve"))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if let note = calibrationTouchupNote, !note.isEmpty {
                    Text(note)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                }
            }

            if isLoadingCalibrationRound {
                HStack(spacing: 10) {
                    ProgressView().tint(theme.accent)
                    Text(t("Tuning next mix from your feedback…"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 48)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 10)], spacing: 12) {
                    ForEach(roundItems.prefix(12)) { rec in
                    let isLoved = draft.lovedItemIDs.contains(rec.id)
                    let isDisliked = draft.dislikedItemIDs.contains(rec.id)
                    Button {
                        cycleCalibration(rec)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            ZStack(alignment: .topTrailing) {
                                IOSArtworkImage(
                                    url: rec.item.artwork,
                                    fallbackURLs: [rec.item.backdrop],
                                    title: rec.item.name,
                                    aspectRatio: 2 / 3
                                )
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .opacity(isDisliked ? 0.45 : 1.0)
                                if isLoved {
                                    Image(systemName: "heart.fill")
                                        .font(.caption.bold())
                                        .foregroundStyle(.white)
                                        .padding(6)
                                        .background(Color.pink, in: Circle())
                                        .padding(6)
                                } else if isDisliked {
                                    Image(systemName: "hand.thumbsdown.fill")
                                        .font(.caption.bold())
                                        .foregroundStyle(.white)
                                        .padding(6)
                                        .background(Color.red, in: Circle())
                                        .padding(6)
                                }
                            }
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(isLoved ? Color.pink : (isDisliked ? Color.red : .clear), lineWidth: 2.5)
                            )
                            Text(rec.item.name)
                                .font(.caption2.weight(.medium))
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .foregroundStyle(.primary)
                        }
                    }
                    .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var stepKidsAgeAndLanguage: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text(t("Kids Age Group")).font(.title3.bold())
                Picker(t("Kids Age Group"), selection: $draft.kidsAgeBand) {
                    Text(t("Ages 3–6")).tag("3-6")
                    Text(t("Ages 7–9")).tag("7-9")
                    Text(t("Ages 10–12")).tag("10-12")
                    Text(t("All Kids")).tag("all")
                }
                .pickerStyle(.segmented)
            }
            stepLanguagesAndFormat
        }
    }

    private var stepKidsWorlds: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t("Favourite Kids Worlds")).font(.title3.bold())
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                ForEach(RecommendationEngine.kidsWorldOptions) { opt in
                    let selected = draft.kidsWorlds.contains(opt.id)
                    Button {
                        toggleValue(opt.id, in: &draft.kidsWorlds)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: selected ? "checkmark.circle.fill" : opt.icon)
                            Text(t(opt.titleKey)).lineLimit(1)
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .padding(.horizontal, 10)
                        .background(selected ? Color.orange : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .foregroundStyle(selected ? .black : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}
