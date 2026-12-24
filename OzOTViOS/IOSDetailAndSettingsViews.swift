import CryptoKit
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
    var maxPixelSize: Int = 520

    @State private var loadedImage: UIImage?
    @State private var didFinishLoading = false

    init(
        url: URL?,
        fallbackURLs: [URL?] = [],
        title: String,
        aspectRatio: CGFloat? = 2 / 3,
        contentMode: ContentMode = .fill,
        allowIMDbRescue: Bool? = nil,
        showsTitleInFallback: Bool = false,
        maxPixelSize: Int = 520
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
        self.maxPixelSize = maxPixelSize
    }

    private var effectiveAllowRescue: Bool {
        if let explicit = allowIMDbRescue { return explicit }
        // Default: rescue Movie & Series posters/backdrops from IMDb, but skip Live TV channel logos (.fit)
        return contentMode == .fill
    }

    private var taskKey: String {
        "\(urls.map(\.absoluteString).joined(separator: "|"))::\(effectiveAllowRescue ? title : "")::\(maxPixelSize > 720 ? "lg" : "sm")"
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
            allowIMDbRescue: effectiveAllowRescue,
            maxPixelSize: maxPixelSize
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
                    allowIMDbRescue: effectiveAllowRescue,
                    maxPixelSize: maxPixelSize
                ) {
                    loadedImage = hit
                    didFinishLoading = true
                    return
                }
                didFinishLoading = false
                let result = await OzArtworkCache.shared.loadImage(
                    urls: urls,
                    fallbackTitle: title,
                    allowIMDbRescue: effectiveAllowRescue,
                    maxPixelSize: maxPixelSize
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
    @Environment(\.appLanguage) private var lang
    @Environment(\.ozTheme) private var theme
    let category: ProviderCategory
    let section: LibrarySection
    let summary: CategoryPreviewSummary?
    let isHidden: Bool

    private static let pageNavy = Color(red: 0.035, green: 0.045, blue: 0.075)

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.09, green: 0.13, blue: 0.21), Self.pageNavy],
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
                .opacity(section == .live ? 0.55 : 0.78)
            }

            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.18),
                    .init(color: Self.pageNavy.opacity(0.72), location: 0.62),
                    .init(color: Self.pageNavy.opacity(0.96), location: 1.0)
                ],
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
                    Text(L10n.format(section == .live ? "{1} channels" : "{1} titles", count.formatted(), language: lang))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(theme.accent)
                }
            }
            .padding(10)
        }
        .frame(height: 118)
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
    private var isWaitingForRating: Bool {
        isLoading && userStore.effectiveMaxMovieRating(settings: appSettings) != "all"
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
                    .disabled(isWaitingForRating)

                    HStack(spacing: 10) {
                        if canResume {
                            Button {
                                attemptPlay(startFromBeginning: true)
                            } label: {
                                Label(t("Start Over"), systemImage: "arrow.counterclockwise")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)
                            .disabled(isWaitingForRating)
                        }

                        Button {
                            userStore.toggleFavourite(movie, in: .movies, playbackURLProvider: { item, sec in
                                store.playbackURL(for: item, section: sec, server: credentials.server, username: credentials.username, password: credentials.password)
                            })
                        } label: {
                            Label(isFavourite ? t("In My List") : t("Add to My List"), systemImage: isFavourite ? "bookmark.fill" : "bookmark")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(isFavourite ? theme.accent : .secondary)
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
        guard !isWaitingForRating else { return }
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
    let onPlayEpisode: (StreamItem, String, [StreamItem], [String: String], Double?) -> Void
    var onSelectPerson: (InSightPerson) -> Void = { _ in }
    let onRequirePIN: (@escaping () -> Void) -> Void

    @State private var details: SeriesDetails?
    @State private var mediaInfo: MediaInfoDetails?
    @State private var selectedSeason: String = ""
    @State private var showWatchedEpisodes = false
    @State private var isLoading = true
    @State private var errorMessage: String?

    private func t(_ key: String) -> String { L10n.t(key, language: lang) }

    private var isFavourite: Bool { userStore.isFavourite(series, in: .series) }
    private var savedEntry: WatchHistoryEntry? { userStore.historyEntry(for: series.id, in: .series) }
    private var seasons: [String] { details?.seasons ?? [] }
    private var episodesInSeason: [StreamItem] { details?.episodes[selectedSeason] ?? [] }
    private var isRestricted: Bool {
        let effectiveMax = userStore.effectiveMaxMovieRating(settings: appSettings)
        return ParentalRatingGuard.isRestricted(ageRating: mediaInfo?.parentsGuide?.ageRating, maxAllowed: effectiveMax)
    }

    private func attemptPlay(_ episode: StreamItem, season: String, queue: [StreamItem], override: Double?) {
        let seasonMap = details?.episodeSeasonMap ?? [:]
        if isRestricted {
            onRequirePIN { onPlayEpisode(episode, season, queue, seasonMap, override) }
        } else {
            onPlayEpisode(episode, season, queue, seasonMap, override)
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
                        Image(systemName: isFavourite ? "bookmark.fill" : "bookmark")
                            .padding(.vertical, 10)
                            .padding(.horizontal, 6)
                    }
                    .buttonStyle(.bordered)
                    .tint(isFavourite ? theme.accent : .secondary)
                    .accessibilityLabel(t(isFavourite ? "Remove from My List" : "Add to My List"))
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
                    let indexedEpisodes = Array(episodesInSeason.enumerated())
                    let watchedIndexed = indexedEpisodes.filter { savedEntry?.isEpisodeWatched($0.element.id) == true }
                    let unwatchedIndexed = indexedEpisodes.filter { savedEntry?.isEpisodeWatched($0.element.id) != true }
                    let watchedCount = watchedIndexed.count
                    let allSeasonWatched = !episodesInSeason.isEmpty && unwatchedIndexed.isEmpty

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(seasons, id: \.self) { season in
                                let epsInS = details?.episodes[season] ?? []
                                let doneInS = epsInS.filter { savedEntry?.isEpisodeWatched($0.id) == true }.count
                                let seasonDone = !epsInS.isEmpty && doneInS == epsInS.count
                                Button {
                                    selectedSeason = season
                                    showWatchedEpisodes = false
                                } label: {
                                    HStack(spacing: 5) {
                                        Text("\(t("Season")) \(season)")
                                        if seasonDone {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(selectedSeason == season ? .black : .green)
                                        } else if doneInS > 0 {
                                            Text("\(doneInS)/\(epsInS.count)")
                                                .font(.caption2.weight(.bold))
                                                .monospacedDigit()
                                                .opacity(0.8)
                                        }
                                    }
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

                    if !episodesInSeason.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 10) {
                                Text(
                                    watchedCount > 0
                                        ? L10n.format("{1} of {2} watched", watchedCount.formatted(), episodesInSeason.count.formatted(), language: lang)
                                        : L10n.format("{1} episodes", episodesInSeason.count.formatted(), language: lang)
                                )
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(allSeasonWatched ? .green : .secondary)

                                Spacer()

                                Button {
                                    userStore.setEpisodesWatched(
                                        series: series,
                                        episodes: episodesInSeason,
                                        seasonNumber: selectedSeason,
                                        watched: !allSeasonWatched,
                                        allEpisodes: details?.allEpisodes ?? episodesInSeason,
                                        seasonForEpisode: { details?.seasonNumber(containing: $0.id) },
                                        playbackURLProvider: { item, sec in
                                            store.playbackURL(for: item, section: sec, server: credentials.server, username: credentials.username, password: credentials.password)
                                        }
                                    )
                                } label: {
                                    Label(
                                        t(allSeasonWatched ? "Mark Season Unwatched" : "Mark Season Watched"),
                                        systemImage: allSeasonWatched ? "eye.slash" : "checkmark.circle"
                                    )
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(allSeasonWatched ? .secondary : theme.accent)
                                }
                                .buttonStyle(.plain)
                            }

                            if watchedCount > 0 {
                                GeometryReader { bar in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.white.opacity(0.12))
                                        Capsule()
                                            .fill(
                                                LinearGradient(
                                                    colors: [.green, theme.accent],
                                                    startPoint: .leading,
                                                    endPoint: .trailing
                                                )
                                            )
                                            .frame(width: max(6, bar.size.width * (Double(watchedCount) / Double(episodesInSeason.count))))
                                    }
                                }
                                .frame(height: 4)
                            }
                        }
                        .padding(.horizontal)
                    }

                    if !unwatchedIndexed.isEmpty {
                        if watchedCount > 0 {
                            Text("\(t("Remaining")) (\(unwatchedIndexed.count))")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(theme.accent)
                                .padding(.horizontal)
                        }
                        LazyVStack(spacing: 12) {
                            ForEach(unwatchedIndexed, id: \.element.id) { epIdx, ep in
                                iosEpisodeRow(ep: ep, epIdx: epIdx, dimmed: false)
                            }
                        }
                        .padding(.horizontal)
                    }

                    if !watchedIndexed.isEmpty {
                        if !unwatchedIndexed.isEmpty {
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    showWatchedEpisodes.toggle()
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.green)
                                    Text("\(t("Watched Episodes")) (\(watchedIndexed.count))")
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(.white)
                                    Spacer()
                                    Image(systemName: showWatchedEpisodes ? "chevron.up" : "chevron.down")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.green)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 11)
                                .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12)
                                        .stroke(Color.green.opacity(0.28), lineWidth: 1)
                                )
                            }
                            .buttonStyle(.plain)
                            .padding(.horizontal)

                            if showWatchedEpisodes {
                                LazyVStack(spacing: 12) {
                                    ForEach(watchedIndexed, id: \.element.id) { epIdx, ep in
                                        iosEpisodeRow(ep: ep, epIdx: epIdx, dimmed: true)
                                    }
                                }
                                .padding(.horizontal)
                            }
                        } else {
                            LazyVStack(spacing: 12) {
                                ForEach(watchedIndexed, id: \.element.id) { epIdx, ep in
                                    iosEpisodeRow(ep: ep, epIdx: epIdx, dimmed: false)
                                }
                            }
                            .padding(.horizontal)
                        }
                    }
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
                userStore.reviewSeriesEpisodes(series: series, details: loaded, isOpened: true)
                selectedSeason = loaded.firstUnwatchedSeason(for: savedEntry) ?? loaded.seasons.first ?? ""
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

    @ViewBuilder
    private func iosEpisodeRow(ep: StreamItem, epIdx: Int, dimmed: Bool) -> some View {
        let isCurrentSaved = savedEntry?.episode?.id == ep.id
        let isCompleted = savedEntry?.isEpisodeWatched(ep.id) == true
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
                        if isCompleted {
                            Label(t("Watched"), systemImage: "checkmark.circle.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.green)
                        } else if let epDownloaded {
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
                userStore.setEpisodeWatched(
                    series: series,
                    episode: ep,
                    seasonNumber: selectedSeason,
                    watched: !isCompleted,
                    allEpisodes: details?.allEpisodes ?? episodesInSeason,
                    seasonForEpisode: { details?.seasonNumber(containing: $0.id) },
                    playbackURLProvider: { item, sec in
                        store.playbackURL(for: item, section: sec, server: credentials.server, username: credentials.username, password: credentials.password)
                    }
                )
            } label: {
                Image(systemName: isCompleted ? "checkmark.circle.fill" : "checkmark.circle")
                    .font(.title3)
                    .foregroundStyle(isCompleted ? .green : .white.opacity(0.65))
            }
            .buttonStyle(.plain)
            .frame(width: 34, height: 34)
            .accessibilityLabel(t(isCompleted ? "Mark as Unwatched" : "Mark as Watched"))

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
                    Image(systemName: "arrow.down.circle.fill")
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
        .opacity(dimmed ? 0.72 : 1.0)
        .contextMenu {
            Button {
                userStore.setEpisodeWatched(
                    series: series,
                    episode: ep,
                    seasonNumber: selectedSeason,
                    watched: !isCompleted,
                    allEpisodes: details?.allEpisodes ?? episodesInSeason,
                    seasonForEpisode: { details?.seasonNumber(containing: $0.id) },
                    playbackURLProvider: { item, sec in
                        store.playbackURL(for: item, section: sec, server: credentials.server, username: credentials.username, password: credentials.password)
                    }
                )
            } label: {
                Label(
                    t(isCompleted ? "Mark as Unwatched" : "Mark as Watched"),
                    systemImage: isCompleted ? "eye.slash" : "checkmark.circle"
                )
            }
            if epIdx > 0 {
                let upToHere = Array(episodesInSeason.prefix(epIdx + 1))
                if upToHere.contains(where: { savedEntry?.isEpisodeWatched($0.id) != true }) {
                    Button {
                        userStore.setEpisodesWatched(
                            series: series,
                            episodes: upToHere,
                            seasonNumber: selectedSeason,
                            watched: true,
                            allEpisodes: details?.allEpisodes ?? episodesInSeason,
                            seasonForEpisode: { details?.seasonNumber(containing: $0.id) },
                            playbackURLProvider: { item, sec in
                                store.playbackURL(for: item, section: sec, server: credentials.server, username: credentials.username, password: credentials.password)
                            }
                        )
                    } label: {
                        Label(t("Mark Episode & Previous as Watched"), systemImage: "checkmark.circle.badge.plus")
                    }
                }
            }
        }
    }
}

// MARK: - Provider Setup Sheet (with Nearby Apple TV Wi-Fi Import)

struct IOSProviderSheet: View {
    struct ActiveStats {
        let liveCount: Int
        let moviesCount: Int
        let seriesCount: Int
        let maxConnections: Int?
        let lastSyncedAt: Date?
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appLanguage) private var lang
    @Environment(\.ozTheme) private var theme

    let initialCredentials: ProviderCredentials
    let initialSync: Bool
    let lanSync: NearbyProviderSync
    var isDemoMode = false
    var activeStats: ActiveStats? = nil
    let onTryDemo: (() -> Void)?
    let onRemoveProvider: (SavedProviderProfile, Bool) -> Void
    let onSave: (SavedProviderRequest, Bool) async -> SavedProviderIssue?

    @State private var draft: SavedProviderDraft?
    @State private var saving = false
    @State private var importStatus: String?
    @State private var showM3UFileImporter = false

    private func t(_ key: String) -> String { L10n.t(key, language: lang) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if draft == nil, !isDemoMode, initialCredentials.isComplete, let stats = activeStats {
                        activeProviderStatsCard(stats)
                    }

                    SavedProvidersPanel(
                        draft: $draft,
                        saving: $saving,
                        active: initialCredentials,
                        syncEnabled: initialSync,
                        isDemoMode: isDemoMode,
                        onPickPlaylist: { showM3UFileImporter = true },
                        onDemo: onTryDemo.map { run in
                            { run(); dismiss() }
                        },
                        onRemove: onRemoveProvider,
                        onSubmit: onSave
                    )

                    if draft == nil && !lanSync.discoveredPeers.isEmpty {
                        Text(t("Nearby Devices on Wi-Fi")).font(.headline)
                        ForEach(lanSync.discoveredPeers) { peer in
                            Button {
                                lanSync.importCredentials(from: peer) { imported in
                                    guard let imported else {
                                        importStatus = lanSync.statusMessage
                                        return
                                    }
                                    if draft == nil && !saving {
                                        importStatus = nil
                                        draft = SavedProviderDraft(credentials: imported)
                                    }
                                }
                            } label: {
                                Label(peer.name, systemImage: "appletv.fill")
                                    .foregroundStyle(theme.accent)
                            }.disabled(saving)
                        }
                    }

                    if let importStatus {
                        Text(importStatus).font(.caption).foregroundStyle(.secondary)
                    }
                    Text(t("OzOTV is a media player only and does not provide channels, playlists, or subscriptions."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(t("Provider Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("Close")) { dismiss() }.disabled(saving)
                }
            }
            .fileImporter(
                isPresented: $showM3UFileImporter,
                allowedContentTypes: [UTType.m3uPlaylist, UTType.plainText, UTType.data],
                allowsMultipleSelection: false
            ) { result in
                do {
                    if let picked = try result.get().first { try importPlaylist(picked) }
                } catch {
                    importStatus = t("Could not import the playlist file. Choose an M3U or M3U8 file and try again.")
                }
            }
            .onAppear { lanSync.startBrowsing() }
            .onDisappear { lanSync.stopBrowsing() }
        }
        .interactiveDismissDisabled(saving)
    }

    private func activeProviderStatsCard(_ stats: ActiveStats) -> some View {
        let fourthLabel = stats.maxConnections != nil ? t("Stream Limit") : t("Last Synced")
        let fourthValue: String = {
            if let maxConn = stats.maxConnections {
                return "\(maxConn) \(maxConn == 1 ? t("stream") : t("streams"))"
            }
            if let synced = stats.lastSyncedAt {
                return synced.formatted(date: .omitted, time: .shortened)
            }
            return t("Connected")
        }()
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(t("Active Library"), systemImage: "checkmark.seal.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(theme.accent)
                Spacer()
                Text(initialCredentials.sourceType == .m3u ? "M3U" : "Xtream")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.08), in: Capsule())
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                statTile(t("Live TV"), stats.liveCount.formatted(), icon: "dot.radiowaves.left.and.right")
                statTile(t("Movies"), stats.moviesCount.formatted(), icon: "film")
                statTile(t("Series"), stats.seriesCount.formatted(), icon: "tv")
                statTile(fourthLabel, fourthValue, icon: stats.maxConnections != nil ? "rectangle.split.2x2" : "clock")
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(theme.accent.opacity(0.28), lineWidth: 1))
    }

    private func statTile(_ label: String, _ value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(theme.accent)
                Text(label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(.headline.weight(.bold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func importPlaylist(_ file: URL) throws {
        guard var draft else { return }
        let accessed = file.startAccessingSecurityScopedResource()
        defer { if accessed { file.stopAccessingSecurityScopedResource() } }
        let files = FileManager.default
        let directory = try files.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("OzOTV", isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        let header = String(decoding: data.prefix(16_384), as: UTF8.self)
        guard header.contains("#EXTM3U") || header.contains("#EXTINF:") else { throw SavedProviderIssue.playlist }
        let legacy = directory.appendingPathComponent("imported-\(file.lastPathComponent)")
        let destination: URL
        if files.contentsEqual(atPath: file.path, andPath: legacy.path) {
            destination = legacy
        } else {
            let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            destination = directory.appendingPathComponent("playlist-\(digest).m3u")
            if !files.fileExists(atPath: destination.path) { try data.write(to: destination, options: .atomic) }
        }
        draft.credentials.sourceType = .m3u
        draft.credentials.server = destination.absoluteString
        if draft.name.isEmpty { draft.name = file.deletingPathExtension().lastPathComponent }
        self.draft = draft
        importStatus = nil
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
    @State private var verifiedPIN: String?

    private func t(_ key: String) -> String { L10n.t(key, language: lang) }

    private var needsCurrentPIN: Bool {
        mode == .unlock || (currentPIN.count == 4 && verifiedPIN != currentPIN)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(needsCurrentPIN ? t("Enter Parental PIN") : t("Set 4-Digit Parental PIN")) {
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

                if mode == .configure && !needsCurrentPIN && currentPIN.count == 4 {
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
                    Button(needsCurrentPIN ? t("Unlock") : t("Save")) {
                        if !needsCurrentPIN {
                            onSavePIN(pinInput)
                            dismiss()
                        } else if pinInput == currentPIN {
                            if mode == .configure {
                                verifiedPIN = currentPIN
                                pinInput = ""
                                errorText = nil
                            } else {
                                onUnlocked()
                                dismiss()
                            }
                        } else {
                            errorText = t("Incorrect PIN")
                            pinInput = ""
                        }
                    }
                    .disabled(pinInput.count != 4 || !pinInput.allSatisfy(\.isNumber))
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
    let onRequirePIN: (@escaping () -> Void) -> Void
    let onRefreshLibrary: () async -> Void
    let onUnhideAllCategories: () -> Void
    var onOpenWatchHistory: (() -> Void)? = nil
    let onClearWatchHistory: () -> Void
    var activeProfileName: String = "Main"
    var lanSync: NearbyProviderSync? = nil
    var onSyncDevicesNow: () async -> Void = {}
    var onSetupAppleTV: (NearbyProviderSync.Peer, String) async -> Bool = { _, _ in false }

    @State private var confirmSignOut = false
    @State private var confirmClearHistory = false
    @State private var confirmReset = false
    @State private var showTraktSheet = false
    @State private var traktConnected = TraktConfigStore.load().isReady
    @State private var showEPGPacksSheet = false
    @State private var setupTargetPeer: NearbyProviderSync.Peer? = nil
    @State private var setupCodeInput: String = ""
    @State private var isSendingSetup: Bool = false
    @State private var setupFeedbackMessage: String? = nil

    private enum Page: String {
        case providers = "Providers & TV Guide"
        case guide = "TV Guide"
        case playback = "Playback"
        case audio = "Audio & Subtitles"
        case subtitleStyle = "Subtitle Style"
        case appearance = "Home & Appearance"
        case profiles = "Profiles & Parental"
        case sync = "Sync & Accounts"
        case about = "About & Legal"
    }

    private func t(_ key: String) -> String { L10n.t(key, language: lang) }

    private func relativeDate(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: lang.localeIdentifier)
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: .now)
    }

    var body: some View {
        List {
            Section {
                providerHeader
            }
            Section(t("Core Watching")) {
                category(
                    .providers, icon: "server.rack", color: .blue,
                    summary: "\(t("TV Guide")) \(onOff(tvGuideEnabled)) · \(refreshLabel(settings.libraryRefreshHours))"
                )
                category(
                    .playback, icon: "play.rectangle.fill", color: .cyan,
                    summary: "\(bufferLabel(settings.liveCachingMs)) · \(t("Auto-Play")) \(onOff(settings.autoPlayNextEpisode))"
                )
                category(
                    .audio, icon: "captions.bubble.fill", color: .purple,
                    summary: "\(t("Audio")): \(trackLanguageName(settings.preferredAudioLanguage)) · \(t("Subtitles")): \(trackLanguageName(settings.preferredSubtitleLanguage))"
                )
            }
            Section(t("Personalization & Family")) {
                category(
                    .appearance, icon: "sparkles", color: .orange,
                    summary: "\(t("Discover")) \(onOff(settings.showSmartRecommendations)) · \(themeName(OzAccentTheme(rawValue: settings.accentTheme) ?? .cyan))"
                )
                category(
                    .profiles, icon: "person.2.fill", color: .green,
                    summary: "\(activeProfileName) · \(t("PIN")) \(onOff(settings.hasParentalPIN))"
                )
            }
            Section(t("Sync & Info")) {
                category(
                    .sync, icon: "arrow.triangle.2.circlepath.circle.fill", color: .indigo,
                    summary: lanSync == nil
                        ? "\(t("Trakt")) \(onOff(traktConnected))"
                        : "\(t("Auto-Sync")) \(onOff(settings.deviceSyncIntervalMinutes >= 0)) · \(t("Trakt")) \(onOff(traktConnected))"
                )
                category(.about, icon: "info.circle.fill", color: .gray, summary: "v\(version)")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(t("Settings"))
        .navigationDestination(for: Page.self) { page in
            destination(for: page)
                .navigationTitle(t(page.rawValue))
                .navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder
    private func destination(for page: Page) -> some View {
        switch page {
        case .providers: providersPage
        case .guide: guidePage
        case .playback: playbackPage
        case .audio: audioPage
        case .subtitleStyle: subtitleStylePage
        case .appearance: appearancePage
        case .profiles: profilesPage
        case .sync: syncPage
        case .about: aboutPage
        }
    }

    private func category(_ page: Page, icon: String, color: Color, summary: String) -> some View {
        NavigationLink(value: page) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(color, in: RoundedRectangle(cornerRadius: 8))
                    .accessibilityHidden(true)
                rowText(t(page.rawValue), summary: summary)
            }
            .padding(.vertical, 2)
        }
    }

    private func rowText(_ title: String, summary: String, summaryLineLimit: Int? = 1) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
            Text(summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(summaryLineLimit)
        }
    }

    private func onOff(_ enabled: Bool) -> String { t(enabled ? "On" : "Off") }

    private var providerSummary: String {
        guard credentials.isComplete else {
            return t(store.isDemoMode ? "Demo Streams" : "No provider configured")
        }
        let name = SavedProviderProfile.displayName(for: credentials, in: SavedProvidersStore.load())
        // A playlist URL can contain credentials. Show only the server address.
        guard let url = URLComponents(string: credentials.normalized.server), let host = url.host, !host.isEmpty else {
            return name
        }
        let address = url.port.map { "\(host):\($0)" } ?? host
        return name == address ? name : "\(name) · \(address)"
    }

    private var librarySyncStatus: String {
        lastLibrarySyncDate.map { "\(t("Last synced")) \(relativeDate($0))" } ?? t("Not synced yet")
    }

    private var providerHeader: some View {
        let peerCount = lanSync?.companionTVPeers.count ?? 0
        return Button(action: onEditProvider) {
            HStack(spacing: 12) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(theme.accent)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(activeProfileName).font(.headline)
                    Text(providerSummary).font(.subheadline)
                    Text(peerCount > 0
                         ? "\(librarySyncStatus) · \(peerCount) \(t(peerCount == 1 ? "nearby Apple TV" : "nearby Apple TVs"))"
                         : librarySyncStatus)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.forward")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 6)
            .foregroundStyle(.primary)
        }
        .accessibilityHint(t("Edit / Switch Provider"))
    }

    private var tvGuideEnabled: Bool {
        store.isTVGuideEnabled(for: credentials)
    }

    private func refreshLabel(_ hours: Int) -> String {
        switch hours {
        case -1: t("Manual")
        case 0: t("Every Launch")
        case 6: t("Every 6 Hours")
        case 12: t("Every 12 Hours")
        case 24: t("Daily (24h)")
        case 72: t("Every 3 Days")
        case 168: t("Weekly")
        default: "\(hours)h"
        }
    }

    private var providersPage: some View {
        let refreshOptions = [0, 24, 168, -1]
        return Form {
            Section {
                Button(action: onEditProvider) {
                    rowText(t("Edit / Switch Provider"), summary: providerSummary, summaryLineLimit: 2)
                        .foregroundStyle(.primary)
                }
                Button {
                    Task { await onRefreshLibrary() }
                } label: {
                    HStack {
                        rowText(t("Refresh Library Now"), summary: librarySyncStatus)
                        if isRefreshingLibrary {
                            Spacer()
                            ProgressView()
                        }
                    }
                }
                .disabled(isRefreshingLibrary || !credentials.isComplete)
                Picker(t("Auto-Refresh"), selection: $settings.libraryRefreshHours) {
                    ForEach(refreshOptions, id: \.self) { hours in
                        Text(refreshLabel(hours)).tag(hours)
                    }
                    if !refreshOptions.contains(settings.libraryRefreshHours) {
                        Text(refreshLabel(settings.libraryRefreshHours)).tag(settings.libraryRefreshHours)
                    }
                }
                .pickerStyle(.navigationLink)
                if credentials.isComplete {
                    NavigationLink(t("TV Guide"), value: Page.guide)
                }
            }
            Section(t("Categories")) {
                Picker(t("Default Category Sort"), selection: $settings.defaultSortAlphabetically) {
                    Text(t("Provider Order")).tag(false)
                    Text(t("A–Z")).tag(true)
                }
                LabeledContent(t("Hidden Categories"), value: hiddenCategoriesCount > 0 ? "\(hiddenCategoriesCount)" : t("None Hidden"))
                if hiddenCategoriesCount > 0 {
                    Button(t("Unhide All")) {
                        if settings.hasParentalPIN {
                            onRequirePIN(onUnhideAllCategories)
                        } else {
                            onUnhideAllCategories()
                        }
                    }
                }
            }
            if credentials.isComplete {
                Section {
                    Button(t("Sign Out"), role: .destructive) { confirmSignOut = true }
                        .confirmationDialog(t("Sign Out of This Provider?"), isPresented: $confirmSignOut, titleVisibility: .visible) {
                            Button(t("Sign Out"), role: .destructive, action: onSignOutProvider)
                            Button(t("Cancel"), role: .cancel) {}
                        }
                }
            }
        }
    }

    private var guidePage: some View {
        let total = store.realLiveChannelCount > 0 ? store.realLiveChannelCount : (store.items[.live]?.count ?? 0)
        let matched = store.linkedEPGChannelByStreamID.count
        let offset = credentials.epgOffsetMinutes
        let options = EPGOffsetFormatter.standardMinuteOptions
        return Form {
            Section {
                Toggle(t("TV Guide"), isOn: Binding(
                    get: { tvGuideEnabled },
                    set: { store.setTVGuideEnabled($0, credentials: credentials) }
                ))
                Button {
                    showEPGPacksSheet = true
                } label: {
                    HStack {
                        rowText(t("Guide Sources"), summary: store.activeEPGPackNames.isEmpty
                                ? t("Auto-matched regional XMLTV & iCloud sync")
                                : store.activeEPGPackNames.prefix(3).joined(separator: " · "))
                            .foregroundStyle(.primary)
                        Spacer()
                        if store.isLoadingXMLTV {
                            ProgressView()
                        } else if tvGuideEnabled {
                            Text("\(matched)/\(total)").font(.subheadline)
                        }
                    }
                }
                Picker(t("Global Time Shift (All Providers)"), selection: Binding(
                    get: { credentials.epgOffsetMinutes },
                    set: { onUpdateGlobalEPGOffset($0) }
                )) {
                    ForEach(options, id: \.self) { minutes in
                        Text(t(EPGOffsetFormatter.label(forMinutes: minutes))).tag(minutes)
                    }
                    if !options.contains(offset) {
                        Text(EPGOffsetFormatter.label(forMinutes: offset)).tag(offset)
                    }
                }
                .pickerStyle(.navigationLink)
            } footer: {
                Text(t("Shifts all guide sources for the active provider. Each saved provider remembers its own time shift."))
            }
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
    }

    private func bufferLabel(_ milliseconds: Int) -> String {
        switch milliseconds {
        case 600: t("Low Latency (0.6s)")
        case 1500: t("Balanced (1.5s)")
        case 3000: t("Stable (3.0s)")
        case 5000: t("Max Stability (5.0s)")
        default: String(format: "%.1fs", locale: Locale(identifier: lang.localeIdentifier), Double(max(milliseconds, 0)) / 1000)
        }
    }

    private var playbackPage: some View {
        Form {
            Section {
                Picker(t("Live Buffer"), selection: $settings.liveCachingMs) {
                    ForEach(LiveCachingPolicy.presetOptionsMs, id: \.self) { milliseconds in
                        Text(bufferLabel(milliseconds)).tag(milliseconds)
                    }
                    if !LiveCachingPolicy.presetOptionsMs.contains(settings.liveCachingMs) {
                        Text(bufferLabel(settings.liveCachingMs)).tag(settings.liveCachingMs)
                    }
                }
                .pickerStyle(.navigationLink)
                Toggle(t("Auto-Play Next Episode"), isOn: $settings.autoPlayNextEpisode)
                Picker(t("Skip Interval"), selection: $settings.skipStepSeconds) {
                    ForEach([15, 30, 60, 120], id: \.self) { seconds in
                        Text("\(seconds)s").tag(seconds)
                    }
                }
                Toggle(t("Even Out Volume"), isOn: $settings.audioNormalization)
            }
            Section {
                Picker(t("Data Saver"), selection: $settings.lowDataMode) {
                    Text(t("Off")).tag("off")
                    Text(t("Auto Cellular")).tag("cellular")
                    Text(t("Always On")).tag("on")
                }
                Toggle(t("Download Over Cellular"), isOn: $settings.downloadOverCellular)
            } header: {
                Text(t("Data Saver"))
            } footer: {
                Text(t("Downloads use Wi-Fi only unless cellular downloads are enabled."))
            }
        }
    }

    private func trackLanguageName(_ code: String) -> String {
        switch code {
        case "off": t("Off")
        case "system": t("System Default")
        case "en": t("English")
        case "ar": t("Arabic")
        default: AppLanguage(rawValue: code)?.displayName ?? code
        }
    }

    private var audioPage: some View {
        Form {
            Section {
                Picker(t("Preferred Audio Language"), selection: $settings.preferredAudioLanguage) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(trackLanguageName(language.rawValue)).tag(language.rawValue)
                    }
                }
                .pickerStyle(.navigationLink)
                Picker(t("Preferred Subtitles"), selection: $settings.preferredSubtitleLanguage) {
                    Text(t("Off")).tag("off")
                    ForEach(AppLanguage.allCases) { language in
                        Text(trackLanguageName(language.rawValue)).tag(language.rawValue)
                    }
                }
                .pickerStyle(.navigationLink)
                NavigationLink(t("Subtitle Style"), value: Page.subtitleStyle)
                Toggle(t("Remember Track Languages"), isOn: $settings.rememberTrackLanguages)
            }
        }
    }

    private var subtitleStylePage: some View {
        Form {
            Section {
                subtitlePreview
                    .listRowInsets(EdgeInsets())
            }
            Section {
                Picker(t("Text Size"), selection: $settings.subtitleSize) {
                    Text(t("Small")).tag("small")
                    Text(t("Medium")).tag("medium")
                    Text(t("Large")).tag("large")
                }
                Picker(t("Color"), selection: $settings.subtitleColor) {
                    Text(t("White")).tag("white")
                    Text(t("Yellow")).tag("yellow")
                    Text(t("Cyan")).tag("cyan")
                    Text(t("Green")).tag("green")
                }
                Picker(t("Background"), selection: $settings.subtitleBackgroundOpacity) {
                    Text(t("None")).tag(0)
                    Text("50%").tag(128)
                    Text("80%").tag(204)
                }
            }
        }
    }

    private var subtitlePreview: some View {
        let rgb = settings.subtitleFreetypeColorRGB
        let color = Color(
            red: Double((rgb >> 16) & 255) / 255,
            green: Double((rgb >> 8) & 255) / 255,
            blue: Double(rgb & 255) / 255
        )
        let font: Font = settings.subtitleSize == "large" ? .title : (settings.subtitleSize == "small" ? .subheadline : .title3)
        return Text(t("This is how your subtitles will look."))
            .font(font.weight(.semibold))
            .foregroundStyle(color)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(.black.opacity(Double(min(max(settings.subtitleBackgroundOpacity, 0), 255)) / 255))
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 128)
            .background(LinearGradient(
                colors: [Color(red: 0.13, green: 0.20, blue: 0.33), Color(red: 0.30, green: 0.32, blue: 0.43)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            .accessibilityLabel(t("Subtitle Preview"))
    }

    private var appearancePage: some View {
        Form {
            Section {
                Picker(t("Open App To"), selection: $settings.startScreen) {
                    Text(t("Home")).tag("home")
                    Text(t("Live TV")).tag("live")
                    Text(t("Favourites")).tag("favourites")
                }
            }
            Section(t("Discover")) {
                Toggle(t("Show Discover Tab"), isOn: $settings.showSmartRecommendations)
                if settings.showSmartRecommendations {
                    Button(action: onConfigureTaste) {
                        rowText(t("Taste & Recommendations"),
                                summary: hasTasteProfile ? tasteSummary : t("Set Up"),
                                summaryLineLimit: 2)
                            .foregroundStyle(.primary)
                    }
                }
                if dismissedRecsCount > 0 {
                    Button(t("Reset Not Interested"), role: .destructive, action: onResetDismissedRecs)
                }
            }
            Section {
                Picker(t("App Language"), selection: $settings.appLanguage) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language == .system ? t("System Default") : language.displayName)
                            .tag(language.rawValue)
                    }
                }
                .pickerStyle(.navigationLink)
            }
            Section(t("Accent Theme")) {
                HStack {
                    ForEach([OzAccentTheme.cyan, .crimson, .amber, .emerald], id: \.rawValue) { option in
                        let selected = option.rawValue == settings.accentTheme
                        Button {
                            settings.accentTheme = option.rawValue
                        } label: {
                            Circle()
                                .fill(option.accent)
                                .frame(width: 30, height: 30)
                                .overlay {
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .font(.footnote.weight(.bold))
                                            .foregroundStyle(.black)
                                    }
                                }
                                .frame(maxWidth: .infinity, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(themeName(option))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
        }
    }

    private func themeName(_ option: OzAccentTheme) -> String {
        switch option {
        case .cyan: t("Cyan Cinema")
        case .crimson: t("Crimson")
        case .amber: t("Amber Gold")
        case .emerald: t("Emerald")
        }
    }

    private var profilesPage: some View {
        Form {
            Section {
                Button(action: onManageProfiles) {
                    LabeledContent(t("Profiles & Kids Mode"), value: activeProfileName)
                }
                .foregroundStyle(.primary)
                Toggle(t("Ask Who's Watching on Launch"), isOn: $settings.showProfilePickerOnLaunch)
            }
            Section(t("Parental Controls")) {
                Button(action: onConfigurePIN) {
                    LabeledContent(t("Parental PIN"), value: onOff(settings.hasParentalPIN))
                }
                .foregroundStyle(.primary)
                if settings.hasParentalPIN {
                    Picker(t("Allowed Movie Rating"), selection: Binding(
                        get: { settings.maxMovieRating },
                        set: { rating in
                            guard rating != settings.maxMovieRating else { return }
                            onRequirePIN { settings.maxMovieRating = rating }
                        }
                    )) {
                        Text(t("All Movies")).tag("all")
                        Text(t("Up to PG-13")).tag("PG-13")
                        Text(t("Up to PG")).tag("PG")
                    }
                }
            }
            Section(t("Watch History")) {
                if let onOpenWatchHistory {
                    Button(action: onOpenWatchHistory) {
                        LabeledContent(t("Watch History"), value: watchHistoryCount > 0 ? "\(watchHistoryCount)" : t("Empty"))
                    }
                    .foregroundStyle(.primary)
                }
                Button(t("Clear Watch History"), role: .destructive) { confirmClearHistory = true }
                    .disabled(watchHistoryCount == 0)
                    .confirmationDialog(t("Clear Watch History?"), isPresented: $confirmClearHistory, titleVisibility: .visible) {
                        Button(t("Clear Watch History"), role: .destructive, action: onClearWatchHistory)
                        Button(t("Cancel"), role: .cancel) {}
                    } message: {
                        Text(t("This removes all saved movies and series progress from your watch history."))
                    }
            }
        }
    }

    private var syncPage: some View {
        Form {
            if let lanSync {
                Section {
                    Button {
                        Task { await onSyncDevicesNow() }
                    } label: {
                        HStack {
                            rowText(t("Sync Now"), summary: deviceSyncStatus(lanSync), summaryLineLimit: nil)
                            if lanSync.isSyncing {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(lanSync.isSyncing || !credentials.isComplete)

                    Toggle(t("Auto-Sync"), isOn: Binding(
                        get: { settings.deviceSyncIntervalMinutes >= 0 },
                        set: { settings.deviceSyncIntervalMinutes = $0 ? 15 : -1 }
                    ))
                } footer: {
                    Text(t("Syncs profiles, taste, watched history & settings with nearby Apple TVs & iCloud"))
                }
                Section(t("Nearby Apple TVs")) {
                    if lanSync.companionTVPeers.isEmpty {
                        Text(t("No nearby Apple TVs")).foregroundStyle(.secondary)
                    } else if credentials.isComplete {
                        ForEach(lanSync.companionTVPeers) { peer in
                            peerRow(peer, needsSetup: lanSync.remotePeerStatus[peer.name]?.needsInitialSetup == true)
                        }
                    } else {
                        Text(t("Add a provider to set up a nearby Apple TV.")).foregroundStyle(.secondary)
                    }
                    if let setupFeedbackMessage {
                        Text(setupFeedbackMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Section(t("Connected Services")) {
                Button {
                    showTraktSheet = true
                } label: {
                    LabeledContent(t("Trakt.tv Sync"), value: t(traktConnected ? "Connected" : "Off"))
                }
                .foregroundStyle(.primary)
            }
        }
        .sheet(isPresented: $showTraktSheet, onDismiss: { traktConnected = TraktConfigStore.load().isReady }) {
            TraktSettingsSheet()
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

    private func deviceSyncStatus(_ lanSync: NearbyProviderSync) -> String {
        if let summary = lanSync.lastSyncSummary, !summary.isEmpty { return summary }
        guard let lastSyncedAt = lanSync.lastSyncedAt else { return t("Not synced yet") }
        let peer = lanSync.lastSyncedPeerName.map { " · \($0)" } ?? ""
        return "\(t("Last synced")) \(relativeDate(lastSyncedAt))\(peer)"
    }

    private func peerRow(_ peer: NearbyProviderSync.Peer, needsSetup: Bool) -> some View {
        Button {
            setupCodeInput = ""
            setupFeedbackMessage = nil
            setupTargetPeer = peer
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "appletv.fill")
                    .foregroundStyle(needsSetup ? theme.accent : .secondary)
                    .accessibilityHidden(true)
                rowText(peer.name, summary: t(needsSetup ? "Ready for initial setup" : "Online on Wi-Fi"))
                    .foregroundStyle(.primary)
                Spacer()
                Text(t(needsSetup ? "Set Up" : "Push"))
                    .font(.subheadline.weight(.semibold))
            }
        }
        .disabled(isSendingSetup)
    }

    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    private var aboutPage: some View {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return Form {
            Section {
                LabeledContent(t("Version"), value: "v\(version) (\(build))")
                Text(t("OzOTV is a media player only and does not provide channels, playlists, or subscriptions."))
                Text(t("Powered by VLCKit (LGPLv2.1+)"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section {
                Button(t("Reset All Settings"), role: .destructive) { confirmReset = true }
                    .confirmationDialog(t("Reset All Settings?"), isPresented: $confirmReset, titleVisibility: .visible) {
                        Button(t("Reset All Settings"), role: .destructive) {
                            let pin = settings.parentalPIN
                            let rating = settings.maxMovieRating
                            var reset = AppSettings.default
                            reset.parentalPIN = pin
                            reset.maxMovieRating = rating
                            settings = reset
                        }
                        Button(t("Cancel"), role: .cancel) {}
                    } message: {
                        Text(t("This restores app defaults. Your providers, watch history, and parental controls are kept."))
                    }
            }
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
