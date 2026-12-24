import SwiftUI

struct MovieDetailsView: View {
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
