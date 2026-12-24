import SwiftUI

struct SeriesDetailsView: View {
    @Environment(\.appLanguage) private var lang
    @Environment(\.ozTheme) private var theme
    @State private var details: SeriesDetails?
    @State private var mediaInfo: MediaInfoDetails?
    @State private var isLoadingMediaInfo = true
    @State private var showingParentsGuide = false
    @State private var selectedSeason: String?
    @State private var showWatchedEpisodes = false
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
    var onToggleEpisodesWatched: (([StreamItem], String?, Bool, [StreamItem], SeriesDetails?, StreamItem) -> Void)? = nil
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

    private var episodeWatchedBadge: some View {
        HStack(spacing: 5) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16, weight: .bold))
            Text(L10n.t("Watched", language: lang))
                .font(.system(size: 16, weight: .heavy, design: .rounded))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .foregroundStyle(.black)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(Color.green.opacity(0.92), in: Capsule())
        .fixedSize(horizontal: false, vertical: true)
    }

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
                        let indexedEpisodes = Array(seasonEpisodes.enumerated())
                        let watchedIndexed = indexedEpisodes.filter { historyEntry?.isEpisodeWatched($0.element.id) == true }
                        let unwatchedIndexed = indexedEpisodes.filter { historyEntry?.isEpisodeWatched($0.element.id) != true }
                        let watchedCount = watchedIndexed.count
                        let allSeasonWatched = !seasonEpisodes.isEmpty && unwatchedIndexed.isEmpty

                        HStack(alignment: .center, spacing: 16) {
                            Text(L10n.t("Episodes", language: lang))
                                .font(.system(size: 40, weight: .bold, design: .rounded))

                            if watchedCount > 0 {
                                Text(L10n.format("{1} of {2} watched", watchedCount.formatted(), seasonEpisodes.count.formatted(), language: lang))
                                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                                    .foregroundStyle(allSeasonWatched ? .green : theme.accent)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 6)
                                    .background((allSeasonWatched ? Color.green : theme.accent).opacity(0.14), in: Capsule())
                            } else {
                                Text(L10n.format("{1} episodes", seasonEpisodes.count.formatted(), language: lang))
                                    .font(.system(size: 28, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.70))
                            }

                            Spacer()

                            if !seasonEpisodes.isEmpty, let onToggleEpisodesWatched {
                                Button {
                                    onToggleEpisodesWatched(
                                        seasonEpisodes,
                                        activeSeason,
                                        !allSeasonWatched,
                                        allEpisodes,
                                        details,
                                        resolvedSeries
                                    )
                                } label: {
                                    Label(
                                        L10n.t(allSeasonWatched ? "Mark Season Unwatched" : "Mark Season Watched", language: lang),
                                        systemImage: allSeasonWatched ? "eye.slash" : "checkmark.circle"
                                    )
                                    .font(.system(size: 24, weight: .bold, design: .rounded))
                                }
                                .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 14, horizontalPadding: 20, verticalPadding: 10))
                            }
                        }
                        .focusSection()

                        ScrollView(.horizontal) {
                            HStack(spacing: 16) {
                                ForEach(details.seasons, id: \.self) { season in
                                    let epsInS = details.episodes[season] ?? []
                                    let doneInS = epsInS.filter { historyEntry?.isEpisodeWatched($0.id) == true }.count
                                    let seasonDone = !epsInS.isEmpty && doneInS == epsInS.count
                                    Button {
                                        selectedSeason = season
                                        showWatchedEpisodes = false
                                    } label: {
                                        HStack(spacing: 8) {
                                            Text(L10n.format("Season {1}", season, language: lang))
                                                .lineLimit(1)
                                            if seasonDone {
                                                Image(systemName: "checkmark.circle.fill")
                                                    .font(.system(size: 24, weight: .bold))
                                                    .foregroundStyle(activeSeason == season ? .black : .green)
                                            } else if doneInS > 0 {
                                                Text("\(doneInS)/\(epsInS.count)")
                                                    .font(.system(size: 21, weight: .bold, design: .rounded))
                                                    .monospacedDigit()
                                                    .opacity(0.82)
                                            }
                                        }
                                    }
                                    .font(.system(size: 31, weight: activeSeason == season ? .bold : .semibold))
                                    .buttonStyle(OzButtonStyle(variant: activeSeason == season ? .primary : .secondary, cornerRadius: 14, horizontalPadding: 24, verticalPadding: 12))
                                }
                            }
                            .padding(.vertical, 6)
                        }
                        .focusSection()

                        if watchedCount > 0, !seasonEpisodes.isEmpty {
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
                                        .frame(width: max(12, bar.size.width * (Double(watchedCount) / Double(seasonEpisodes.count))))
                                }
                            }
                            .frame(height: 6)
                        }

                        let hasEpisodeSnapshots = seasonEpisodes.contains { $0.artwork != nil }

                        if !unwatchedIndexed.isEmpty {
                            if watchedCount > 0 {
                                Text("\(L10n.t("Remaining", language: lang)) (\(unwatchedIndexed.count))")
                                    .font(.system(size: 26, weight: .bold, design: .rounded))
                                    .foregroundStyle(theme.accent)
                            }
                            episodeGrid(
                                entries: unwatchedIndexed,
                                seasonEpisodes: seasonEpisodes,
                                allEpisodes: allEpisodes,
                                details: details,
                                hasEpisodeSnapshots: hasEpisodeSnapshots,
                                dimmed: false
                            )
                            .id("unwatched-\(activeSeason ?? "")")
                        }

                        if !watchedIndexed.isEmpty {
                            if !unwatchedIndexed.isEmpty {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        showWatchedEpisodes.toggle()
                                    }
                                } label: {
                                    HStack(spacing: 12) {
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 26, weight: .bold))
                                            .foregroundStyle(.green)
                                        Text("\(L10n.t("Watched Episodes", language: lang)) (\(watchedIndexed.count))")
                                            .font(.system(size: 28, weight: .bold, design: .rounded))
                                            .foregroundStyle(.white)
                                        Spacer()
                                        Label(
                                            L10n.t(showWatchedEpisodes ? "Hide" : "Show", language: lang),
                                            systemImage: showWatchedEpisodes ? "chevron.up" : "chevron.down"
                                        )
                                        .font(.system(size: 24, weight: .bold, design: .rounded))
                                        .foregroundStyle(.green)
                                    }
                                    .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(OzButtonStyle(variant: .subtle, cornerRadius: 16, horizontalPadding: 24, verticalPadding: 14, focusScale: 1.015))
                                .focusSection()

                                if showWatchedEpisodes {
                                    episodeGrid(
                                        entries: watchedIndexed,
                                        seasonEpisodes: seasonEpisodes,
                                        allEpisodes: allEpisodes,
                                        details: details,
                                        hasEpisodeSnapshots: hasEpisodeSnapshots,
                                        dimmed: true
                                    )
                                    .id("watched-\(activeSeason ?? "")")
                                }
                            } else {
                                episodeGrid(
                                    entries: watchedIndexed,
                                    seasonEpisodes: seasonEpisodes,
                                    allEpisodes: allEpisodes,
                                    details: details,
                                    hasEpisodeSnapshots: hasEpisodeSnapshots,
                                    dimmed: false
                                )
                                .id("all-watched-\(activeSeason ?? "")")
                            }
                        }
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
                        let chosenSeason = loaded.firstUnwatchedSeason(for: historyEntry) ?? loaded.seasons.first
                        selectedSeason = chosenSeason
                        let seasonEps = loaded.episodes[chosenSeason ?? ""] ?? []
                        let preferredID: String? = {
                            if let savedFocus = initialFocusedEpisodeID,
                               seasonEps.contains(where: { $0.id == savedFocus && historyEntry?.isEpisodeWatched($0.id) != true }) {
                                return savedFocus
                            }
                            if let activeEp = historyEntry?.episode?.id,
                               seasonEps.contains(where: { $0.id == activeEp && historyEntry?.isEpisodeWatched($0.id) != true }) {
                                return activeEp
                            }
                            return seasonEps.first(where: { historyEntry?.isEpisodeWatched($0.id) != true })?.id
                                ?? initialFocusedEpisodeID.flatMap { id in seasonEps.contains(where: { $0.id == id }) ? id : nil }
                                ?? seasonEps.first?.id
                        }()
                        if let preferredID {
                            DispatchQueue.main.async {
                                proxy.scrollTo(preferredID, anchor: .center)
                                focusedEpisodeID = preferredID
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

    @ViewBuilder
    private func episodeGrid(
        entries: [(offset: Int, element: StreamItem)],
        seasonEpisodes: [StreamItem],
        allEpisodes: [StreamItem],
        details: SeriesDetails,
        hasEpisodeSnapshots: Bool,
        dimmed: Bool
    ) -> some View {
        LazyVGrid(
            columns: hasEpisodeSnapshots ? snapshotEpisodeColumns : compactEpisodeColumns,
            spacing: hasEpisodeSnapshots ? 20 : 16
        ) {
            ForEach(entries, id: \.element.id) { index, episode in
                let number = episode.episodeNumber ?? (index + 1)
                let isCurrentEpisode = historyEntry?.episode?.id == episode.id
                let isWatchedEp = historyEntry?.isEpisodeWatched(episode.id) == true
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
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: true)
                                        .foregroundStyle(isCurrentEpisode ? .black : .white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(
                                            isCurrentEpisode
                                                ? theme.accent
                                                : Color.white.opacity(0.20),
                                            in: Capsule()
                                        )
                                    if isWatchedEp {
                                        episodeWatchedBadge
                                    } else if let epDLJob {
                                        Text("\(Int(epDLJob.progress * 100))%")
                                            .font(.system(size: 19, weight: .heavy, design: .rounded))
                                            .monospacedDigit()
                                            .lineLimit(1)
                                            .fixedSize(horizontal: true, vertical: true)
                                            .foregroundStyle(.black)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background((epDLJob.state == .paused ? Color.orange : theme.accent).opacity(0.92), in: Capsule())
                                    } else if epIsDownloaded {
                                        Image(systemName: "arrow.down.circle.fill")
                                            .font(.system(size: 23, weight: .bold))
                                            .foregroundStyle(.green)
                                    }
                                    Spacer(minLength: 4)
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
                        .opacity(dimmed ? 0.80 : 1.0)
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Text(String(format: "E%02d", number))
                                    .font(.system(size: 23, weight: .heavy, design: .rounded))
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: true)
                                    .foregroundStyle(isCurrentEpisode ? .black : .white)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 4)
                                    .background(
                                        isCurrentEpisode
                                            ? theme.accent
                                            : Color.white.opacity(0.18),
                                        in: Capsule()
                                    )
                                if isWatchedEp {
                                    episodeWatchedBadge
                                }
                                Spacer(minLength: 4)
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
                        .opacity(dimmed ? 0.80 : 1.0)
                    }
                }
                .buttonStyle(OzCardButtonStyle(cornerRadius: 15, focusScale: 1.04))
                .focused($focusedEpisodeID, equals: episode.id)
                .id(episode.id)
                .contextMenu {
                    let epDownloaded = downloadManager.downloadedItem(section: .series, itemID: episode.id)
                    let epJob = downloadManager.activeJob(section: .series, itemID: episode.id)
                    if let onToggleEpisodesWatched {
                        Button {
                            onToggleEpisodesWatched([episode], activeSeason, !isWatchedEp, allEpisodes, details, resolvedSeries)
                        } label: {
                            Label(
                                L10n.t(isWatchedEp ? "Mark as Unwatched" : "Mark as Watched", language: lang),
                                systemImage: isWatchedEp ? "eye.slash" : "checkmark.circle"
                            )
                        }
                        if index > 0 {
                            let upToHere = Array(seasonEpisodes.prefix(index + 1))
                            if upToHere.contains(where: { historyEntry?.isEpisodeWatched($0.id) != true }) {
                                Button {
                                    onToggleEpisodesWatched(upToHere, activeSeason, true, allEpisodes, details, resolvedSeries)
                                } label: {
                                    Label(L10n.t("Mark Episode & Previous as Watched", language: lang), systemImage: "checkmark.circle.badge.plus")
                                }
                            }
                        }
                    }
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
        .focusSection()
    }
}

struct MediaMetadataChipsBar: View {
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

struct ParentsGuideCardView: View {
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
