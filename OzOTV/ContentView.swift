import SwiftUI
import VLCKit
import UIKit
import Observation

private enum LibrarySection: String, CaseIterable, Identifiable {
    case live = "Live"
    case movies = "Movies"
    case series = "Series"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .live: "dot.radiowaves.left.and.right"
        case .movies: "film"
        case .series: "tv"
        }
    }
}

private struct StreamItem: Identifiable, Decodable {
    let id: String
    let name: String
    var streamID: String?
    var categoryID: String?
    var containerExtension: String?
    var episodeNumber: Int?
    var directSource: URL?
    var artwork: URL?

    enum CodingKeys: String, CodingKey {
        case name, title, streamID = "stream_id", artwork = "stream_icon"
        case id, seriesID = "series_id", cover, categoryID = "category_id"
        case containerExtension = "container_extension", directSource = "direct_source"
        case episodeNumber = "episode_num"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let decodedName = try values.decodeIfPresent(String.self, forKey: .name)
            ?? values.decodeIfPresent(String.self, forKey: .title)
        name = decodedName ?? "Untitled"
        categoryID = Self.stringValue(for: .categoryID, in: values)
        containerExtension = try values.decodeIfPresent(String.self, forKey: .containerExtension)
        episodeNumber = try values.decodeIfPresent(Int.self, forKey: .episodeNumber)
        directSource = try values.decodeIfPresent(String.self, forKey: .directSource).flatMap(URL.init(string:))
        let fallbackID = Self.stringValue(for: .id, in: values)
        streamID = Self.stringValue(for: .streamID, in: values)
            ?? fallbackID
            ?? Self.stringValue(for: .seriesID, in: values)
        id = streamID ?? fallbackID ?? name
        let image = try values.decodeIfPresent(String.self, forKey: .artwork)
            ?? values.decodeIfPresent(String.self, forKey: .cover)
        artwork = image.flatMap(URL.init(string:))
    }

    private static func stringValue(
        for key: CodingKeys,
        in values: KeyedDecodingContainer<CodingKeys>
    ) -> String? {
        if let value = try? values.decode(String.self, forKey: key) {
            return value
        }
        if let value = try? values.decode(Int.self, forKey: key) {
            return String(value)
        }
        return nil
    }

    var episodeTitle: String {
        if name != "Untitled" { return name }
        if let episodeNumber { return "Episode \(episodeNumber)" }
        return "Episode"
    }
}

private struct ProviderCategory: Identifiable, Decodable {
    let id: String
    let name: String

    enum CodingKeys: String, CodingKey {
        case id = "category_id"
        case name = "category_name"
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.decodeIfPresent(String.self, forKey: .name) ?? "Other"
        if let stringID = try? values.decode(String.self, forKey: .id) {
            id = stringID
        } else if let integerID = try? values.decode(Int.self, forKey: .id) {
            id = String(integerID)
        } else {
            id = name
        }
    }
}

private struct SeriesDetails: Decodable {
    let info: SeriesMetadata?
    let episodes: [String: [StreamItem]]

    var seasons: [String] {
        episodes.keys.sorted { (Int($0) ?? 0) < (Int($1) ?? 0) }
    }
}

private struct SeriesMetadata: Decodable {
    let name: String?
    let plot: String?
    let cover: URL?

    enum CodingKeys: String, CodingKey {
        case name, plot, cover
    }
}

@MainActor
@Observable
private final class IPTVStore {
    var items: [LibrarySection: [StreamItem]] = [:]
    var categories: [LibrarySection: [ProviderCategory]] = [:]
    var isLoading = false
    var message: String?

    func connect(server: String, username: String, password: String) async {
        guard let base = URL(string: server.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            message = "Enter a valid server URL."
            return
        }
        isLoading = true
        message = nil
        defer { isLoading = false }

        do {
            async let live = fetch(base: base, username: username, password: password, action: "get_live_streams")
            async let movies = fetch(base: base, username: username, password: password, action: "get_vod_streams")
            async let series = fetch(base: base, username: username, password: password, action: "get_series")
            async let liveCategories = fetchCategories(base: base, username: username, password: password, action: "get_live_categories")
            async let movieCategories = fetchCategories(base: base, username: username, password: password, action: "get_vod_categories")
            async let seriesCategories = fetchCategories(base: base, username: username, password: password, action: "get_series_categories")
            items = [.live: try await live, .movies: try await movies, .series: try await series]
            categories = [
                .live: try await liveCategories,
                .movies: try await movieCategories,
                .series: try await seriesCategories
            ]
            let total = items.values.reduce(0) { $0 + $1.count }
            message = total > 0 ? "Connected · \(total) titles loaded" : "Connected, but this account has no titles."
        } catch {
            message = error.localizedDescription
        }
    }

    private func fetch(base: URL, username: String, password: String, action: String) async throws -> [StreamItem] {
        let data = try await fetchData(base: base, username: username, password: password, action: action)
        return try JSONDecoder().decode([StreamItem].self, from: data)
    }

    private func fetchCategories(base: URL, username: String, password: String, action: String) async throws -> [ProviderCategory] {
        let data = try await fetchData(base: base, username: username, password: password, action: action)
        return try JSONDecoder().decode([ProviderCategory].self, from: data)
    }

    private func fetchData(
        base: URL,
        username: String,
        password: String,
        action: String,
        additionalQueryItems: [URLQueryItem] = []
    ) async throws -> Data {
        guard var components = URLComponents(url: base.appendingPathComponent("player_api.php"), resolvingAgainstBaseURL: false) else {
            throw URLError(.badURL)
        }
        components.queryItems = [
            URLQueryItem(name: "username", value: username),
            URLQueryItem(name: "password", value: password),
            URLQueryItem(name: "action", value: action)
        ] + additionalQueryItems
        guard let url = components.url else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }

    func fetchSeriesDetails(seriesID: String, server: String, username: String, password: String) async throws -> SeriesDetails {
        guard let base = URL(string: server) else { throw URLError(.badURL) }
        let data = try await fetchData(
            base: base,
            username: username,
            password: password,
            action: "get_series_info",
            additionalQueryItems: [URLQueryItem(name: "series_id", value: seriesID)]
        )
        return try JSONDecoder().decode(SeriesDetails.self, from: data)
    }

    func playbackURL(for item: StreamItem, section: LibrarySection, server: String, username: String, password: String) -> URL? {
        if let directSource = item.directSource {
            return directSource
        }
        guard let id = item.streamID, let base = URL(string: server) else { return nil }
        let folder: String
        let ext: String
        switch section {
        case .live:
            folder = "live"
            ext = item.containerExtension ?? "ts"
        case .movies:
            folder = "movie"
            ext = item.containerExtension ?? "mp4"
        case .series:
            folder = "series"
            ext = item.containerExtension ?? "mp4"
        }
        return base.appendingPathComponent(folder)
            .appendingPathComponent(username)
            .appendingPathComponent(password)
            .appendingPathComponent("\(id).\(ext)")
    }

}

struct ContentView: View {
    @AppStorage("iptv.server") private var server = ""
    @AppStorage("iptv.username") private var username = ""
    @AppStorage("iptv.password") private var password = ""
    @State private var store = IPTVStore()
    @State private var selectedSection: LibrarySection?
    @State private var selectedCategoryID: String?
    @State private var showingSettings = false
    @State private var selectedItem: StreamItem?
    @State private var selectedSeries: StreamItem?
    @State private var searchText = ""
    @State private var sortAlphabetically = false
    @FocusState private var focusedStreamItemID: String?

    private let background = Color(red: 0.035, green: 0.045, blue: 0.075)

    private var activeSection: LibrarySection {
        selectedSection ?? .live
    }

    private var pageIdentity: String {
        if let item = selectedItem {
            return "player-\(item.id)"
        }
        if let series = selectedSeries {
            return "series-\(series.id)"
        }
        if let section = selectedSection {
            if let selectedCategoryID {
                return "category-\(section.id)-\(selectedCategoryID)"
            }
            return "section-\(section.id)"
        }
        return "home"
    }

    private var pageTransition: AnyTransition {
        .opacity.combined(with: .scale(scale: 0.985))
    }

    var body: some View {
        ZStack {
            background.ignoresSafeArea()

            if let item = selectedItem {
                if let url = store.playbackURL(
                    for: item,
                    section: selectedSeries == nil ? activeSection : .series,
                    server: server,
                    username: username,
                    password: password
                ) {
                    PlayerView(
                        url: url,
                        title: item.name
                    ) {
                        selectedItem = nil
                    }
                    .id(pageIdentity)
                    .transition(pageTransition)
                } else {
                    Color.black.overlay(
                        Text("This stream does not have a playable URL.")
                            .foregroundStyle(.white)
                    )
                    .id(pageIdentity)
                    .transition(pageTransition)
                }
            } else if let series = selectedSeries {
                SeriesDetailsView(
                    series: series,
                    loadDetails: {
                        try await store.fetchSeriesDetails(
                            seriesID: series.streamID ?? series.id,
                            server: server,
                            username: username,
                            password: password
                        )
                    },
                    onBack: {
                        selectedSeries = nil
                    },
                    onPlayEpisode: { episode in
                        selectedItem = episode
                    }
                )
                .id(pageIdentity)
                .transition(pageTransition)
            } else if let section = selectedSection {
                sectionScreen(section)
                    .id(pageIdentity)
                    .transition(pageTransition)
            } else {
                homeScreen
                    .id(pageIdentity)
                    .transition(pageTransition)
            }
        }
        .animation(.easeInOut(duration: 0.24), value: pageIdentity)
        .preferredColorScheme(.dark)
        .onExitCommand {
            if selectedItem != nil {
                selectedItem = nil
            } else if selectedSeries != nil {
                selectedSeries = nil
            } else if selectedCategoryID != nil {
                selectedCategoryID = nil
                searchText = ""
                sortAlphabetically = false
            } else if selectedSection != nil {
                selectedSection = nil
            }
        }
        .sheet(isPresented: $showingSettings) {
            ProviderSettingsView(server: $server, username: $username, password: $password) {
                Task { await store.connect(server: server, username: username, password: password) }
            }
        }
        .task {
            let launchConfiguration = ProcessInfo.processInfo.environment
            if server.isEmpty, let configuredServer = launchConfiguration["OZOTV_SERVER"] {
                server = configuredServer
            }
            if username.isEmpty, let configuredUsername = launchConfiguration["OZOTV_USERNAME"] {
                username = configuredUsername
            }
            if password.isEmpty, let configuredPassword = launchConfiguration["OZOTV_PASSWORD"] {
                password = configuredPassword
            }

            if !server.isEmpty && !username.isEmpty {
                await store.connect(server: server, username: username, password: password)
            }
        }
    }

    private var homeScreen: some View {
        let titleCount = store.items.values.reduce(0) { $0 + $1.count }
        let categoryCount = store.categories.values.reduce(0) { $0 + $1.count }

        return VStack(alignment: .leading, spacing: 22) {
            header

            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Your library")
                        .font(.system(size: 31, weight: .bold, design: .rounded))
                    Text("Choose a section to start watching")
                        .font(.system(size: 19))
                        .foregroundStyle(.white.opacity(0.62))
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 6) {
                    if titleCount > 0 {
                        Text(titleCount.formatted())
                            .font(.system(size: 24, weight: .bold, design: .rounded))
                            .foregroundStyle(.cyan)
                        Text("titles across \(categoryCount.formatted()) categories")
                            .font(.system(size: 17))
                            .foregroundStyle(.white.opacity(0.58))
                    } else {
                        Text(store.isLoading ? "Loading your library…" : "Your library is ready to browse")
                            .font(.system(size: 17))
                            .foregroundStyle(.white.opacity(0.58))
                    }
                }
            }

            HStack(spacing: 36) {
                ForEach(LibrarySection.allCases) { section in
                    let itemCount = store.items[section]?.count ?? 0
                    let sectionCategoryCount = store.categories[section]?.count ?? 0

                    Button {
                        selectedSection = section
                        selectedCategoryID = nil
                    } label: {
                        LibrarySectionCard(
                            section: section,
                            isSelected: false,
                            subtitle: itemCount > 0
                                ? "\(itemCount.formatted()) titles · \(sectionCategoryCount.formatted()) categories"
                                : "Browse \(section.rawValue.lowercased())"
                        )
                    }
                    .buttonStyle(.card)
                    .frame(maxWidth: .infinity)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(54)
    }

    private func sectionScreen(_ section: LibrarySection) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Button {
                    if selectedCategoryID != nil {
                        selectedCategoryID = nil
                        searchText = ""
                        sortAlphabetically = false
                    } else {
                        selectedSection = nil
                    }
                } label: {
                    Label(selectedCategoryID == nil ? "Home" : "Categories", systemImage: "chevron.left")
                }
                .buttonStyle(.plain)

                Text(
                    (store.categories[section] ?? [])
                        .first(where: { $0.id == selectedCategoryID })?.name
                        ?? "\(section.rawValue) Categories"
                )
                .font(.system(size: 24, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.75)

                if selectedCategoryID != nil && section != .live {
                    HStack(spacing: 12) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.white.opacity(0.65))
                        TextField("Search…", text: $searchText)
                            .font(.system(size: 17))
                            .textFieldStyle(.plain)
                            .frame(maxWidth: 260)
                        Button {
                            sortAlphabetically.toggle()
                        } label: {
                            Image(systemName: sortAlphabetically ? "arrow.up" : "list.bullet")
                                .font(.system(size: 18, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(sortAlphabetically ? "Use provider order" : "Sort A to Z")
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
                    .background(.white.opacity(0.10), in: Capsule())
                }

                Spacer()

                if store.isLoading {
                    ProgressView().tint(.cyan)
                }

                Button {
                    Task { await store.connect(server: server, username: username, password: password) }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)

                Button {
                    showingSettings = true
                } label: {
                    Label("Provider", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(.bordered)
            }
            .padding(.horizontal, selectedCategoryID != nil && section != .live ? 14 : 0)
            .padding(.vertical, selectedCategoryID != nil && section != .live ? 10 : 0)
            .background(
                selectedCategoryID != nil && section != .live
                    ? Color(red: 0.025, green: 0.15, blue: 0.18)
                    : Color.clear,
                in: RoundedRectangle(cornerRadius: 24)
            )

            library
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 54)
        .padding(.vertical, 30)
    }

    private var header: some View {
        HStack {
            HStack(spacing: 12) {
                Image(systemName: "play.tv")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.cyan)
                Text("OzOTV")
                    .font(.system(size: 29, weight: .black, design: .rounded))
                    .tracking(2.5)
            }
            Spacer()
            if let message = store.message {
                Text(message.hasPrefix("Connected") ? "Connected" : "Connection issue")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
            }
            Button {
                showingSettings = true
            } label: {
                Label("Provider", systemImage: "slider.horizontal.3")
                    .font(.system(size: 17, weight: .semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            }
            .buttonStyle(.bordered)
            .tint(.white.opacity(0.15))
        }
    }

    private var welcome: some View {
        HStack(spacing: 54) {
            VStack(alignment: .leading, spacing: 22) {
                Text("Your screen.\nYour universe.")
                    .font(.system(size: 46, weight: .bold, design: .rounded))
                    .lineSpacing(3)
                Text("Bring live channels, movies and series together in one place.")
                    .font(.system(size: 19))
                    .foregroundStyle(.white.opacity(0.68))
                    .frame(maxWidth: 510, alignment: .leading)
                Button {
                    showingSettings = true
                } label: {
                    Label("Connect a provider", systemImage: "link")
                        .font(.system(size: 18, weight: .semibold))
                        .padding(.horizontal, 26)
                        .padding(.vertical, 16)
                }
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
                .padding(.top, 8)
            }
            Spacer()
            ZStack {
                RoundedRectangle(cornerRadius: 36)
                    .fill(LinearGradient(colors: [.cyan.opacity(0.27), .purple.opacity(0.24), .blue.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "play.tv")
                    .font(.system(size: 132, weight: .ultraLight))
                    .foregroundStyle(.white.opacity(0.82))
            }
            .frame(width: 330, height: 260)
        }
        .padding(.top, 50)
        .frame(maxHeight: .infinity)
    }

    private var sectionPicker: some View {
        HStack(spacing: 18) {
            ForEach(LibrarySection.allCases) { section in
                Button {
                    selectedSection = section
                    selectedCategoryID = nil
                } label: {
                    LibrarySectionCard(section: section, isSelected: selectedSection == section)
                }
                .buttonStyle(.card)
                .frame(maxWidth: .infinity)
            }
            if store.isLoading {
                ProgressView().tint(.cyan)
                    .padding(.horizontal, 12)
            }
            Button {
                Task { await store.connect(server: server, username: username, password: password) }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 18, weight: .semibold))
                    .padding(16)
            }
            .buttonStyle(.bordered)
            .tint(.white.opacity(0.2))
            .accessibilityLabel("Refresh library")
        }
    }

    @ViewBuilder
    private var library: some View {
        let categories = store.categories[activeSection] ?? []
        let allItems = store.items[activeSection] ?? []
        let categoryCounts = allItems.reduce(into: [String: Int]()) { counts, item in
            if let categoryID = item.categoryID {
                counts[categoryID, default: 0] += 1
            }
        }

        if categories.isEmpty {
            ContentUnavailableView(
                "No categories available",
                systemImage: activeSection.icon,
                description: Text("Refresh your provider to reload its library.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if selectedCategoryID == nil {
            ScrollView(.vertical) {
                LazyVGrid(
                    columns: Array(
                        repeating: GridItem(.flexible(), spacing: 18),
                        count: 4
                    ),
                    alignment: .center,
                    spacing: 18
                ) {
                    ForEach(categories) { category in
                        let count = categoryCounts[category.id, default: 0]
                        Button {
                            selectedCategoryID = category.id
                            searchText = ""
                            sortAlphabetically = false
                        } label: {
                            VStack(spacing: 8) {
                                Image(systemName: activeSection.icon)
                                    .font(.system(size: 48, weight: .medium))
                                    .foregroundStyle(.cyan)
                                    .frame(maxWidth: .infinity)
                                Text(category.name)
                                    .font(.system(size: 17, weight: .semibold))
                                    .multilineTextAlignment(.center)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text("\(count) titles")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.white.opacity(0.55))
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, minHeight: 138)
                            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                        }
                        .buttonStyle(.card)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 14)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let activeCategory = categories.first(where: { $0.id == selectedCategoryID })
            let categoryItems = allItems.filter { item in
                item.categoryID == activeCategory?.id
                    && (activeSection == .live || searchText.isEmpty || item.name.localizedCaseInsensitiveContains(searchText))
            }
            let visibleItems = sortAlphabetically && activeSection != .live
                ? categoryItems.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                : categoryItems
            let columns = activeSection == .live
                ? Array(repeating: GridItem(.flexible(), spacing: 18), count: 4)
                : [GridItem(.adaptive(minimum: 165, maximum: 210), spacing: 12)]

            VStack(alignment: .leading, spacing: 12) {
                if activeSection == .live {
                    HStack {
                        Text("CHANNELS")
                            .font(.system(size: 13, weight: .bold))
                            .tracking(2)
                            .foregroundStyle(.white.opacity(0.5))
                        Spacer()
                        Text("\(visibleItems.count) titles")
                            .font(.system(size: 17))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }

                if visibleItems.isEmpty {
                    ContentUnavailableView(
                        searchText.isEmpty ? "This category is empty" : "No matching titles",
                        systemImage: activeSection.icon,
                        description: Text(searchText.isEmpty
                            ? "Choose another category or refresh the provider."
                            : "Try a different search.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView(.vertical) {
                        LazyVGrid(
                            columns: columns,
                            alignment: .center,
                            spacing: activeSection == .live ? 18 : 12
                        ) {
                            ForEach(visibleItems) { item in
                                Button {
                                    if activeSection == .series {
                                        selectedSeries = item
                                    } else {
                                        selectedItem = item
                                    }
                                } label: {
                                    StreamCard(item: item, section: activeSection)
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.card)
                                .focused($focusedStreamItemID, equals: item.id)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 14)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .task(id: searchText) {
                        guard !searchText.isEmpty else { return }
                        do {
                            try await Task.sleep(nanoseconds: 450_000_000)
                        } catch {
                            return
                        }
                        focusedStreamItemID = visibleItems.first?.id
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

private struct LibrarySectionCard: View {
    let section: LibrarySection
    let isSelected: Bool
    var subtitle: String = ""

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
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 18)
                .fill(
                    LinearGradient(
                        colors: tileColors,
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Image(systemName: section.icon)
                .font(.system(size: 60, weight: .medium))
                .foregroundStyle(tileAccent)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.bottom, 34)
            VStack(alignment: .leading, spacing: 7) {
                Text(section.rawValue.uppercased())
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .tracking(1.5)
                    .foregroundStyle(.white)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.58))
                        .lineLimit(1)
                }
            }
            .padding(.leading, 20)
            .padding(.bottom, 17)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 300)
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(tileAccent.opacity(isSelected ? 0.8 : 0.42), lineWidth: isSelected ? 3 : 1.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .combine)
    }
}

private struct StreamCard: View {
    let item: StreamItem
    let section: LibrarySection

    @ViewBuilder
    var body: some View {
        if section == .live {
            VStack(spacing: 6) {
                artwork(size: 52)
                Text(item.name)
                    .font(.system(size: 17, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
            }
            .padding(8)
            .frame(maxWidth: .infinity, minHeight: 90)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 18))
        } else {
            ZStack(alignment: .bottomLeading) {
                GeometryReader { geometry in
                    AsyncImage(url: item.artwork) { image in
                        image.resizable()
                            .scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipped()
                    } placeholder: {
                        LinearGradient(
                            colors: [.indigo.opacity(0.7), .cyan.opacity(0.2)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .overlay {
                            Image(systemName: section.icon)
                                .font(.system(size: 32, weight: .light))
                                .foregroundStyle(.white.opacity(0.75))
                        }
                    }
                }

                LinearGradient(
                    colors: [.clear, .black.opacity(0.88)],
                    startPoint: .center,
                    endPoint: .bottom
                )

                Text(item.name)
                    .font(.system(size: 17, weight: .semibold))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(3)
                    .padding(7)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 270)
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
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
    @State private var details: SeriesDetails?
    @State private var selectedSeason: String?
    @State private var errorMessage: String?

    let series: StreamItem
    let loadDetails: () async throws -> SeriesDetails
    let onBack: () -> Void
    let onPlayEpisode: (StreamItem) -> Void

    private var activeSeason: String? {
        selectedSeason ?? details?.seasons.first
    }

    var body: some View {
        ZStack {
            Color(red: 0.035, green: 0.045, blue: 0.075).ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    Button {
                        onBack()
                    } label: {
                        Label("Series", systemImage: "chevron.left")
                            .font(.system(size: 18, weight: .semibold))
                    }
                    .buttonStyle(.plain)

                    HStack(alignment: .top, spacing: 34) {
                        AsyncImage(url: details?.info?.cover ?? series.artwork) { image in
                            image.resizable().scaledToFill()
                        } placeholder: {
                            RoundedRectangle(cornerRadius: 18)
                                .fill(.white.opacity(0.08))
                                .overlay(Image(systemName: "tv").font(.system(size: 52)).foregroundStyle(.white.opacity(0.5)))
                        }
                        .frame(width: 220, height: 300)
                        .clipShape(RoundedRectangle(cornerRadius: 18))

                        VStack(alignment: .leading, spacing: 18) {
                            Text(details?.info?.name ?? series.name)
                                .font(.system(size: 31, weight: .bold, design: .rounded))
                            if let plot = details?.info?.plot, !plot.isEmpty {
                                Text(plot)
                                     .font(.system(size: 19))
                                    .foregroundStyle(.white.opacity(0.72))
                                    .lineLimit(5)
                            }
                            if details == nil && errorMessage == nil {
                                ProgressView("Loading episodes…").tint(.cyan)
                            }
                            if let errorMessage {
                                Text(errorMessage)
                                    .font(.system(size: 17))
                                    .foregroundStyle(.orange)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if let details, !details.seasons.isEmpty {
                        Text("EPISODES")
                            .font(.system(size: 13, weight: .bold))
                            .tracking(2)
                            .foregroundStyle(.white.opacity(0.55))
                        ScrollView(.horizontal) {
                            HStack(spacing: 12) {
                                ForEach(details.seasons, id: \.self) { season in
                                    Button("Season \(season)") { selectedSeason = season }
                                        .font(.system(size: 16, weight: .semibold))
                                        .buttonStyle(.bordered)
                                        .tint(activeSeason == season ? .cyan : .white.opacity(0.55))
                                }
                            }
                        }
                        LazyVStack(spacing: 10) {
                            ForEach(details.episodes[activeSeason ?? ""] ?? []) { episode in
                                Button {
                                    onPlayEpisode(episode)
                                } label: {
                                    HStack(spacing: 18) {
                                        Image(systemName: "play.fill")
                                            .foregroundStyle(.cyan)
                                        Text(episode.episodeTitle)
                                            .font(.system(size: 18, weight: .semibold))
                                        Spacer()
                                        if let extensionName = episode.containerExtension {
                                            Text(extensionName.uppercased())
                                                .font(.system(size: 12, design: .monospaced))
                                                .foregroundStyle(.white.opacity(0.45))
                                        }
                                    }
                                    .padding(18)
                                    .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
                                }
                                .buttonStyle(.card)
                            }
                        }
                    }
                }
                .padding(.horizontal, 64)
                .padding(.vertical, 40)
            }
        }
        .task {
            do {
                details = try await loadDetails()
                selectedSeason = details?.seasons.first
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

private struct ProviderSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var server: String
    @Binding var username: String
    @Binding var password: String
    let onConnect: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("Connect your provider")
                .font(.system(size: 28, weight: .bold))
            Text("Enter your Xtream Codes compatible API details.")
                .foregroundStyle(.secondary)
            TextField("Server URL (https://example.com:8080)", text: $server)
                .font(.system(size: 17))
#if !os(macOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
#endif
            TextField("Username", text: $username)
                .font(.system(size: 17))
#if !os(macOS)
                .textInputAutocapitalization(.never)
#endif
            SecureField("Password", text: $password)
                .font(.system(size: 17))
            HStack(spacing: 18) {
                Button("Cancel") { dismiss() }
                    .font(.system(size: 16, weight: .semibold))
                    .buttonStyle(.bordered)
                Button("Save & Connect") {
                    onConnect()
                    dismiss()
                }
                .font(.system(size: 16, weight: .semibold))
                .buttonStyle(.borderedProminent)
                .tint(.cyan)
                .disabled(server.isEmpty || username.isEmpty || password.isEmpty)
            }
        }
        .padding(48)
        .frame(width: 700)
    }
}

private struct VLCPlayerSurface: UIViewRepresentable {
    let player: VLCMediaPlayer

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        player.drawable = view
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        player.drawable = uiView
    }

}

private struct PlayerView: View {
    @State private var player = VLCMediaPlayer()
    @State private var playbackMessage: String?
    let providerURL: URL
    let title: String
    let onBack: () -> Void

    init(url: URL, title: String, onBack: @escaping () -> Void) {
        self.providerURL = url
        self.title = title
        self.onBack = onBack
    }

    private static func url(_ url: URL, replacingExtensionWith extensionName: String) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        components.path = URL(fileURLWithPath: components.path)
            .deletingPathExtension()
            .appendingPathExtension(extensionName)
            .path
        return components.url
    }

    private func selectFormat(_ extensionName: String, title: String) {
        guard let formatURL = Self.url(providerURL, replacingExtensionWith: extensionName) else { return }
        selectURL(formatURL, title: title)
    }

    private func selectURL(_ url: URL, title: String) {
        playbackMessage = "Opening \(title)…"
        player.stop()
        player.media = VLCMedia(url: url)
        player.play()
        Task {
            let deadline = ContinuousClock.now + .seconds(15)
            while ContinuousClock.now < deadline {
                guard !Task.isCancelled else { return }
                if player.isPlaying {
                    playbackMessage = nil
                    return
                }
                if player.state == .error {
                    playbackMessage = "Could not play this stream. Try another format."
                    return
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
            playbackMessage = player.isPlaying
                ? nil
                : "Playback has not started. Try another stream format."
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            VLCPlayerSurface(player: player)
                .ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                Button {
                    onBack()
                } label: {
                    Label(title, systemImage: "chevron.left")
                        .lineLimit(1)
                        .padding(14)
                        .background(.black.opacity(0.65), in: Capsule())
                }

                Menu("Stream format") {
                    Button("Provider format (.\(providerURL.pathExtension))") {
                        selectURL(providerURL, title: "provider format")
                    }
                    Button("MPEG-TS (.ts)") {
                        selectFormat("ts", title: "MPEG-TS")
                    }
                    Button("HLS (.m3u8)") {
                        selectFormat("m3u8", title: "HLS")
                    }
                }
                .padding(12)
                .background(.black.opacity(0.65), in: Capsule())
            }
            .padding(32)

            if let playbackMessage {
                Text(playbackMessage)
                    .font(.system(size: 18, weight: .semibold))
                    .multilineTextAlignment(.center)
                    .padding(24)
                    .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 14))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            selectURL(providerURL, title: "provider format")
        }
        .onDisappear {
            player.stop()
            player.drawable = nil
        }
    }
}


#Preview {
    ContentView()
}
