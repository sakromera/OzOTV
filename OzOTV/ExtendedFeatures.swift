import Foundation
import zlib

// MARK: - M3U / M3U8 Playlist Parser

nonisolated struct M3UParseResult: Sendable {
    var live: [StreamItem]
    var movies: [StreamItem]
    var series: [StreamItem]
    var liveCategories: [ProviderCategory]
    var movieCategories: [ProviderCategory]
    var seriesCategories: [ProviderCategory]
    var embeddedEPGURL: URL?

    var totalCount: Int { live.count + movies.count + series.count }
}

nonisolated enum M3UParser {
    private static let vodExtensions: Set<String> = ["mp4", "mkv", "avi", "mov", "m4v", "wmv", "flv", "webm"]
    private static let attributeRegex = try? NSRegularExpression(pattern: #"([A-Za-z0-9_-]+)\s*=\s*"([^"]*)""#)
    private static let episodePatternRegex = try? NSRegularExpression(pattern: #"\bS\d{1,2}\s?E\d{1,2}\b"#, options: [.caseInsensitive])

    static func parse(_ rawText: String) -> M3UParseResult {
        let lines = rawText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }

        var embeddedEPGURL: URL?
        var live: [StreamItem] = []
        var movies: [StreamItem] = []
        var series: [StreamItem] = []

        var liveCatMap: [String: String] = [:]
        var movieCatMap: [String: String] = [:]
        var seriesCatMap: [String: String] = [:]
        var liveCatOrder: [String] = []
        var movieCatOrder: [String] = []
        var seriesCatOrder: [String] = []

        var pendingAttrs: [String: String]?
        var pendingTitle: String?
        var pendingGroupOverride: String?
        var index = 0

        for line in lines {
            if line.hasPrefix("#EXTM3U") {
                let attrs = parseAttributes(line)
                if embeddedEPGURL == nil,
                   let rawEPG = attrs["url-tvg"] ?? attrs["x-tvg-url"] ?? attrs["tvg-url"],
                   let firstURL = rawEPG.split(separator: ",").first.map(String.init),
                   let url = URL(string: firstURL.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    embeddedEPGURL = url
                }
                continue
            }
            if line.hasPrefix("#EXTGRP:") {
                pendingGroupOverride = String(line.dropFirst("#EXTGRP:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                continue
            }
            if line.hasPrefix("#EXTINF:") {
                let body = String(line.dropFirst("#EXTINF:".count))
                let (header, title) = splitExtInf(body)
                pendingAttrs = parseAttributes(header)
                pendingTitle = title
                continue
            }
            if line.hasPrefix("#") {
                continue
            }

            guard let streamURL = URL(string: line),
                  let scheme = streamURL.scheme?.lowercased(),
                  scheme == "http" || scheme == "https" || scheme == "rtmp" || scheme == "rtsp" else {
                pendingAttrs = nil
                pendingTitle = nil
                pendingGroupOverride = nil
                continue
            }

            let attrs = pendingAttrs ?? [:]
            let rawName = pendingTitle?.trimmingCharacters(in: .whitespacesAndNewlines)
            let tvgName = attrs["tvg-name"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (rawName?.isEmpty == false ? rawName : nil)
                ?? (tvgName?.isEmpty == false ? tvgName : nil)
                ?? streamURL.lastPathComponent
            let groupTitle = (attrs["group-title"]?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                ?? (pendingGroupOverride?.isEmpty == false ? pendingGroupOverride : nil)
                ?? "Uncategorized"
            let section = classify(name: name, group: groupTitle, url: streamURL)

            let catID = categoryID(for: groupTitle, section: section)
            switch section {
            case .live:
                if liveCatMap[catID] == nil {
                    liveCatMap[catID] = groupTitle
                    liveCatOrder.append(catID)
                }
            case .movies:
                if movieCatMap[catID] == nil {
                    movieCatMap[catID] = groupTitle
                    movieCatOrder.append(catID)
                }
            case .series:
                if seriesCatMap[catID] == nil {
                    seriesCatMap[catID] = groupTitle
                    seriesCatOrder.append(catID)
                }
            }

            index += 1
            let tvgID = attrs["tvg-id"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let logoURL = attrs["tvg-logo"].flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            let catchupDays = attrs["catchup-days"].flatMap(Int.init) ?? attrs["timeshift"].flatMap(Int.init)
            let catchupSource = attrs["catchup-source"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasCatchup = (attrs["catchup"]?.isEmpty == false) || (catchupDays ?? 0) > 0 || (catchupSource?.isEmpty == false)
            let ext = streamURL.pathExtension.lowercased()
            let itemID = "m3u-\(index)-\(stableHash(line))"

            let item = StreamItem(
                id: itemID,
                name: name.isEmpty ? "Channel \(index)" : name,
                streamID: itemID,
                categoryID: catID,
                containerExtension: ext.isEmpty ? nil : ext,
                directSource: streamURL,
                artwork: logoURL,
                epgChannelID: (tvgID?.isEmpty == false) ? tvgID : nil,
                tvArchive: hasCatchup ? true : nil,
                tvArchiveDurationDays: catchupDays,
                catchupSourceTemplate: (catchupSource?.isEmpty == false) ? catchupSource : nil
            )

            switch section {
            case .live: live.append(item)
            case .movies: movies.append(item)
            case .series: series.append(item)
            }

            pendingAttrs = nil
            pendingTitle = nil
            pendingGroupOverride = nil
        }

        return M3UParseResult(
            live: live,
            movies: movies,
            series: series,
            liveCategories: liveCatOrder.compactMap { id in liveCatMap[id].map { ProviderCategory(id: id, name: $0) } },
            movieCategories: movieCatOrder.compactMap { id in movieCatMap[id].map { ProviderCategory(id: id, name: $0) } },
            seriesCategories: seriesCatOrder.compactMap { id in seriesCatMap[id].map { ProviderCategory(id: id, name: $0) } },
            embeddedEPGURL: embeddedEPGURL
        )
    }

    private static func splitExtInf(_ body: String) -> (String, String) {
        var inQuotes = false
        var lastComma: String.Index?
        for idx in body.indices {
            let ch = body[idx]
            if ch == "\"" {
                inQuotes.toggle()
            } else if ch == "," && !inQuotes {
                lastComma = idx
            }
        }
        guard let comma = lastComma else { return (body, "") }
        let header = String(body[..<comma])
        let title = String(body[body.index(after: comma)...])
        return (header, title)
    }

    static func parseAttributes(_ header: String) -> [String: String] {
        var result: [String: String] = [:]
        guard let regex = attributeRegex else { return result }
        let range = NSRange(header.startIndex..., in: header)
        for match in regex.matches(in: header, range: range) {
            guard let keyRange = Range(match.range(at: 1), in: header),
                  let valRange = Range(match.range(at: 2), in: header) else { continue }
            result[header[keyRange].lowercased()] = String(header[valRange])
        }
        return result
    }

    private static func classify(name: String, group: String, url: URL) -> LibrarySection {
        let lowerGroup = group.lowercased()
        let lowerPath = url.path.lowercased()
        let ext = url.pathExtension.lowercased()

        if lowerPath.contains("/series/") || lowerGroup.contains("series") || lowerGroup.contains("tv show") || lowerGroup.contains("episodes") {
            return .series
        }
        if let epRegex = episodePatternRegex,
           epRegex.firstMatch(in: name, range: NSRange(name.startIndex..., in: name)) != nil {
            return .series
        }
        if lowerPath.contains("/movie/") || lowerGroup.contains("vod") || lowerGroup.contains("movie") || lowerGroup.contains("film") || vodExtensions.contains(ext) {
            return .movies
        }
        return .live
    }

    private static func categoryID(for group: String, section: LibrarySection) -> String {
        "m3u-\(section.id)-\(stableHash(group.lowercased()))"
    }

    private static func stableHash(_ text: String) -> String {
        var hash: UInt64 = 1469598103934665603
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return String(hash, radix: 16)
    }
}

// MARK: - XMLTV EPG Parser (Raw XML & .xml.gz)

nonisolated enum XMLTVParser {
    static func parse(data: Data, maxProgramsPerChannel: Int = 80) -> [String: [EPGProgram]] {
        let xmlData = isGzipped(data) ? (gunzip(data) ?? data) : data
        let delegate = XMLTVDelegate(maxPerChannel: maxProgramsPerChannel)
        let parser = XMLParser(data: xmlData)
        parser.delegate = delegate
        parser.parse()
        return delegate.result.mapValues { list in
            list.sorted { $0.start < $1.start }
        }
    }

    static func isGzipped(_ data: Data) -> Bool {
        data.count >= 2 && data[data.startIndex] == 0x1F && data[data.index(after: data.startIndex)] == 0x8B
    }

    static func gunzip(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        var stream = z_stream()
        let status = inflateInit2_(&stream, 16 + MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { return nil }
        defer { inflateEnd(&stream) }

        var output = Data(capacity: max(data.count * 4, 4096))
        let chunkSize = 65536
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let success: Bool = data.withUnsafeBytes { rawInput in
            guard let base = rawInput.bindMemory(to: UInt8.self).baseAddress else { return false }
            stream.next_in = UnsafeMutablePointer(mutating: base)
            stream.avail_in = uInt(data.count)

            while true {
                let res: Int32 = buffer.withUnsafeMutableBufferPointer { outBuf in
                    stream.next_out = outBuf.baseAddress
                    stream.avail_out = uInt(chunkSize)
                    return inflate(&stream, Z_NO_FLUSH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    output.append(contentsOf: buffer[0..<produced])
                }
                if res == Z_STREAM_END { return true }
                if res != Z_OK { return false }
            }
        }
        return success ? output : nil
    }

    static func parseDate(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        // Fast zero-allocation ASCII parse for standard XMLTV "yyyyMMddHHmmss [+/-HHMM]" (called 10k-100k+ times)
        let bytes = Array(trimmed.utf8)
        if bytes.count >= 14, bytes[0..<14].allSatisfy({ $0 >= 48 && $0 <= 57 }) {
            func digits(_ start: Int, _ len: Int) -> Int {
                var v = 0
                for i in start..<(start + len) { v = v * 10 + Int(bytes[i] - 48) }
                return v
            }
            let year = digits(0, 4)
            let month = digits(4, 2)
            let day = digits(6, 2)
            let hour = digits(8, 2)
            let minute = digits(10, 2)
            let second = digits(12, 2)
            var tzOffsetSeconds = 0
            var idx = 14
            while idx < bytes.count && bytes[idx] == 32 { idx += 1 }
            if idx + 5 <= bytes.count, (bytes[idx] == 43 || bytes[idx] == 45),
               bytes[(idx + 1)..<(idx + 5)].allSatisfy({ $0 >= 48 && $0 <= 57 }) {
                let sign = bytes[idx] == 45 ? -1 : 1
                let tzH = digits(idx + 1, 2)
                let tzM = digits(idx + 3, 2)
                tzOffsetSeconds = sign * (tzH * 3600 + tzM * 60)
            }
            var comps = DateComponents()
            comps.calendar = Calendar(identifier: .gregorian)
            comps.timeZone = TimeZone(secondsFromGMT: tzOffsetSeconds)
            comps.year = year
            comps.month = month
            comps.day = day
            comps.hour = hour
            comps.minute = minute
            comps.second = second
            if let date = comps.date { return date }
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.date(from: trimmed)
    }

    private final class XMLTVDelegate: NSObject, XMLParserDelegate {
        let maxPerChannel: Int
        var result: [String: [EPGProgram]] = [:]

        private var currentChannel: String?
        private var currentStart: Date?
        private var currentEnd: Date?
        private var currentTitle = ""
        private var currentDesc = ""
        private var activeElement: String?
        private let cutoffPast = Date().addingTimeInterval(-7 * 86400)
        private let cutoffFuture = Date().addingTimeInterval(3 * 86400)

        init(maxPerChannel: Int) {
            self.maxPerChannel = maxPerChannel
        }

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            let lower = elementName.lowercased()
            if lower == "programme" {
                currentChannel = attributeDict["channel"]?.trimmingCharacters(in: .whitespacesAndNewlines)
                currentStart = attributeDict["start"].flatMap(XMLTVParser.parseDate)
                currentEnd = attributeDict["stop"].flatMap(XMLTVParser.parseDate)
                currentTitle = ""
                currentDesc = ""
            } else if currentChannel != nil && (lower == "title" || lower == "desc") {
                activeElement = lower
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            switch activeElement {
            case "title": currentTitle += string
            case "desc": currentDesc += string
            default: break
            }
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            let lower = elementName.lowercased()
            if lower == activeElement {
                activeElement = nil
            } else if lower == "programme" {
                defer {
                    currentChannel = nil
                    currentStart = nil
                    currentEnd = nil
                    currentTitle = ""
                    currentDesc = ""
                }
                guard let channel = currentChannel, !channel.isEmpty,
                      let start = currentStart,
                      let end = currentEnd,
                      end > start,
                      end >= cutoffPast,
                      start <= cutoffFuture else { return }
                let title = currentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { return }
                let key = channel.lowercased()
                if (result[key]?.count ?? 0) >= maxPerChannel { return }
                let desc = currentDesc.trimmingCharacters(in: .whitespacesAndNewlines)
                let program = EPGProgram(
                    id: "\(key)-\(Int(start.timeIntervalSince1970))",
                    title: title,
                    description: desc,
                    start: start,
                    end: end
                )
                result[key, default: []].append(program)
            }
        }
    }
}

// MARK: - Catch-Up TV / Timeshift URL Builder

nonisolated enum CatchUpURLBuilder {
    static func isEligible(_ program: EPGProgram, for item: StreamItem, now: Date = .now) -> Bool {
        guard item.supportsCatchUp else { return false }
        guard program.start < now else { return false }
        let days = max(item.tvArchiveDurationDays ?? 3, 1)
        let earliest = now.addingTimeInterval(-Double(days) * 86400)
        return program.end >= earliest
    }

    static func buildURL(
        for item: StreamItem,
        program: EPGProgram,
        credentials: ProviderCredentials
    ) -> URL? {
        let durationMinutes = max(Int(ceil(program.end.timeIntervalSince(program.start) / 60.0)), 1)
        let startEpoch = Int(program.start.timeIntervalSince1970)
        let endEpoch = Int(program.end.timeIntervalSince1970)
        let durationSeconds = max(endEpoch - startEpoch, 60)

        if let template = item.catchupSourceTemplate, !template.isEmpty {
            let expanded = template
                .replacingOccurrences(of: "${start}", with: "\(startEpoch)")
                .replacingOccurrences(of: "${timestamp}", with: "\(startEpoch)")
                .replacingOccurrences(of: "${end}", with: "\(endEpoch)")
                .replacingOccurrences(of: "${duration}", with: "\(durationSeconds)")
                .replacingOccurrences(of: "{utc}", with: "\(startEpoch)")
                .replacingOccurrences(of: "{utcend}", with: "\(endEpoch)")
                .replacingOccurrences(of: "{duration}", with: "\(durationSeconds)")
            if let direct = URL(string: expanded), direct.scheme != nil {
                return direct
            }
            if let base = item.directSource?.absoluteString {
                let separator = base.contains("?") ? "&" : "?"
                let cleanSuffix = expanded.hasPrefix("?") || expanded.hasPrefix("&") ? String(expanded.dropFirst()) : expanded
                return URL(string: "\(base)\(separator)\(cleanSuffix)")
            }
        }

        let clean = credentials.normalized
        guard !clean.isM3U,
              let base = URL(string: clean.server),
              let streamID = item.streamID, !streamID.isEmpty,
              !clean.username.isEmpty, !clean.password.isEmpty else {
            return nil
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd:HH-mm"
        let startToken = formatter.string(from: program.start)

        return base
            .appendingPathComponent("timeshift")
            .appendingPathComponent(clean.username)
            .appendingPathComponent(clean.password)
            .appendingPathComponent("\(durationMinutes)")
            .appendingPathComponent(startToken)
            .appendingPathComponent("\(streamID).ts")
    }
}

// MARK: - Full TV Guide Grid Timeline Math

nonisolated struct TVGuideTimeline: Equatable, Sendable {
    let windowStart: Date
    let windowEnd: Date
    let slotMinutes: Int

    init(anchor: Date = .now, hoursBack: Int = 2, hoursAhead: Int = 10, slotMinutes: Int = 30) {
        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: anchor)
        let flooredMinute = ((comps.minute ?? 0) / slotMinutes) * slotMinutes
        var baseComps = comps
        baseComps.minute = flooredMinute
        baseComps.second = 0
        let floored = cal.date(from: baseComps) ?? anchor
        self.windowStart = floored.addingTimeInterval(-Double(hoursBack) * 3600)
        self.windowEnd = floored.addingTimeInterval(Double(hoursAhead) * 3600)
        self.slotMinutes = slotMinutes
    }

    var totalMinutes: Double {
        max(windowEnd.timeIntervalSince(windowStart) / 60.0, Double(slotMinutes))
    }

    var slotDates: [Date] {
        var dates: [Date] = []
        var cursor = windowStart
        let step = TimeInterval(slotMinutes * 60)
        while cursor < windowEnd {
            dates.append(cursor)
            cursor = cursor.addingTimeInterval(step)
        }
        return dates
    }

    func xOffset(for date: Date, pointsPerMinute: Double) -> Double {
        max(date.timeIntervalSince(windowStart) / 60.0, 0) * pointsPerMinute
    }

    func clampedFrame(for program: EPGProgram, pointsPerMinute: Double) -> (x: Double, width: Double)? {
        let clampedStart = max(program.start, windowStart)
        let clampedEnd = min(program.end, windowEnd)
        guard clampedEnd > clampedStart else { return nil }
        let x = clampedStart.timeIntervalSince(windowStart) / 60.0 * pointsPerMinute
        let w = max((clampedEnd.timeIntervalSince(clampedStart) / 60.0) * pointsPerMinute, 28)
        return (x, w)
    }

    func visiblePrograms(from programs: [EPGProgram]) -> [EPGProgram] {
        programs
            .filter { $0.end > windowStart && $0.start < windowEnd }
            .sorted { $0.start < $1.start }
    }
}

// MARK: - Program Reminders (iOS Local Notifications)

nonisolated struct ProgramReminder: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: String
    var channelID: String
    var channelName: String
    var programTitle: String
    var startDate: Date
    var streamURLString: String?
}

nonisolated enum ProgramReminderStore {
    private static let key = "ozotv.programReminders.v1"

    static func load(defaults: UserDefaults = .standard, now: Date = .now) -> [ProgramReminder] {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode([ProgramReminder].self, from: data) else {
            return []
        }
        return decoded
            .filter { $0.startDate > now.addingTimeInterval(-300) }
            .sorted { $0.startDate < $1.startDate }
    }

    static func save(_ reminders: [ProgramReminder], defaults: UserDefaults = .standard) {
        let trimmed = Array(reminders.prefix(40))
        guard let data = try? JSONEncoder().encode(trimmed) else { return }
        defaults.set(data, forKey: key)
    }
}

// MARK: - Custom Channel Lists & Pinned Categories

nonisolated struct CustomChannelList: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: String
    var name: String
    var channelIDs: [String]
    var updatedAt: Date

    init(id: String = UUID().uuidString, name: String, channelIDs: [String] = [], updatedAt: Date = .now) {
        self.id = id
        self.name = name
        self.channelIDs = channelIDs
        self.updatedAt = updatedAt
    }
}

nonisolated enum CustomChannelListManager {
    static func adding(channelID: String, to listID: String, in lists: [CustomChannelList]) -> [CustomChannelList] {
        lists.map { list in
            guard list.id == listID else { return list }
            var copy = list
            if !copy.channelIDs.contains(channelID) {
                copy.channelIDs.append(channelID)
                copy.updatedAt = .now
            }
            return copy
        }
    }

    static func removing(channelID: String, from listID: String, in lists: [CustomChannelList]) -> [CustomChannelList] {
        lists.map { list in
            guard list.id == listID else { return list }
            var copy = list
            copy.channelIDs.removeAll { $0 == channelID }
            copy.updatedAt = .now
            return copy
        }
    }

    static func movingChannel(in listID: String, from sourceIndex: Int, to destinationIndex: Int, in lists: [CustomChannelList]) -> [CustomChannelList] {
        lists.map { list in
            guard list.id == listID,
                  sourceIndex >= 0, sourceIndex < list.channelIDs.count else { return list }
            var copy = list
            let moved = copy.channelIDs.remove(at: sourceIndex)
            let clamped = max(0, min(destinationIndex, copy.channelIDs.count))
            copy.channelIDs.insert(moved, at: clamped)
            copy.updatedAt = .now
            return copy
        }
    }

    static func resolveItems(for list: CustomChannelList, allLiveItems: [StreamItem]) -> [StreamItem] {
        let lookup = Dictionary(allLiveItems.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return list.channelIDs.compactMap { lookup[$0] }
    }
}

// MARK: - Instant Channel Zapping & Last-Channel Recall

nonisolated enum ChannelZapper {
    static func nextChannel(after current: StreamItem, in channels: [StreamItem]) -> StreamItem? {
        guard channels.count > 1,
              let idx = channels.firstIndex(where: { $0.id == current.id }) else { return nil }
        return channels[(idx + 1) % channels.count]
    }

    static func previousChannel(before current: StreamItem, in channels: [StreamItem]) -> StreamItem? {
        guard channels.count > 1,
              let idx = channels.firstIndex(where: { $0.id == current.id }) else { return nil }
        return channels[(idx - 1 + channels.count) % channels.count]
    }
}

nonisolated struct LastChannelRecall: Codable, Equatable, Sendable {
    var currentChannelID: String?
    var previousChannelID: String?

    mutating func recordTune(to channelID: String) {
        guard currentChannelID != channelID else { return }
        previousChannelID = currentChannelID
        currentChannelID = channelID
    }
}

// MARK: - Multi-User & Kids Profiles

nonisolated struct UserProfile: Identifiable, Codable, Equatable, Hashable, Sendable {
    static let defaultID = "default"

    var id: String
    var name: String
    var avatarSymbol: String
    var accentTheme: String
    var isKids: Bool
    var maxRating: String

    static let mainDefault = UserProfile(
        id: defaultID,
        name: "Main",
        avatarSymbol: "person.crop.circle.fill",
        accentTheme: "cyan",
        isKids: false,
        maxRating: "all"
    )

    static let kidsTemplate = UserProfile(
        id: "kids",
        name: "Kids",
        avatarSymbol: "figure.and.child.holdinghands",
        accentTheme: "amber",
        isKids: true,
        maxRating: "PG"
    )

    var storagePrefix: String {
        id == Self.defaultID ? "" : "profile.\(id)."
    }
}

nonisolated enum UserProfileStore {
    private static let profilesKey = "ozotv.userProfiles.v1"
    private static let activeIDKey = "ozotv.activeUserProfileID.v1"

    static func loadProfiles(defaults: UserDefaults = .standard) -> [UserProfile] {
        guard let data = defaults.data(forKey: profilesKey),
              let decoded = try? JSONDecoder().decode([UserProfile].self, from: data),
              !decoded.isEmpty else {
            return [.mainDefault]
        }
        return decoded
    }

    static func saveProfiles(_ profiles: [UserProfile], defaults: UserDefaults = .standard) {
        let nonEmpty = profiles.isEmpty ? [.mainDefault] : Array(profiles.prefix(6))
        guard let data = try? JSONEncoder().encode(nonEmpty) else { return }
        defaults.set(data, forKey: profilesKey)
    }

    static func activeProfileID(defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: activeIDKey) ?? UserProfile.defaultID
    }

    static func setActiveProfileID(_ id: String, defaults: UserDefaults = .standard) {
        defaults.set(id, forKey: activeIDKey)
    }
}

// MARK: - Bonjour Handoff ("Send to Apple TV") Wire Envelope

nonisolated struct HandoffPlaybackPayload: Codable, Equatable, Sendable {
    var item: StreamItem
    var section: LibrarySection
    var playbackURLString: String
    var positionSeconds: Double
    var senderName: String
    var seriesTitle: String?
    var seasonNumber: Int?
    var episodeNumber: Int?
    var sentAt: Date

    var playbackURL: URL? { URL(string: playbackURLString) }
}

nonisolated enum NearbySyncMessage: Equatable, Sendable {
    case credentials(ProviderCredentials)
    case handoff(HandoffPlaybackPayload)
}

nonisolated struct NearbySyncEnvelope: Codable, Sendable {
    enum Kind: String, Codable, Sendable {
        case credentials
        case handoff
    }

    var kind: Kind
    var credentials: ProviderCredentials?
    var handoff: HandoffPlaybackPayload?

    static func encode(_ message: NearbySyncMessage) -> Data? {
        switch message {
        case .credentials(let creds):
            return try? JSONEncoder().encode(NearbySyncEnvelope(kind: .credentials, credentials: creds.normalized, handoff: nil))
        case .handoff(let payload):
            return try? JSONEncoder().encode(NearbySyncEnvelope(kind: .handoff, credentials: nil, handoff: payload))
        }
    }

    static func decode(from data: Data) -> NearbySyncMessage? {
        if let envelope = try? JSONDecoder().decode(NearbySyncEnvelope.self, from: data) {
            switch envelope.kind {
            case .credentials:
                if let creds = envelope.credentials?.normalized, creds.isComplete {
                    return .credentials(creds)
                }
            case .handoff:
                if let handoff = envelope.handoff {
                    return .handoff(handoff)
                }
            }
        }
        // Backwards-compatible fallback for older clients sending raw ProviderCredentials JSON
        if let rawCreds = try? JSONDecoder().decode(ProviderCredentials.self, from: data).normalized,
           rawCreds.isComplete {
            return .credentials(rawCreds)
        }
        return nil
    }
}

// MARK: - Stream Diagnostics HUD ("Stats for Nerds")

nonisolated struct StreamDiagnosticsSnapshot: Equatable, Sendable {
    var resolution: String
    var videoCodec: String
    var fps: String
    var bitrate: String
    var audioInfo: String
    var droppedFrames: Int
    var lateFrames: Int
    var decoderMode: String

    static let empty = StreamDiagnosticsSnapshot(
        resolution: "—",
        videoCodec: "—",
        fps: "—",
        bitrate: "—",
        audioInfo: "—",
        droppedFrames: 0,
        lateFrames: 0,
        decoderMode: "HW"
    )
}

nonisolated enum StreamDiagnosticsFormatter {
    static func fourCCName(_ code: UInt32) -> String {
        guard code != 0 else { return "—" }
        let bytes: [UInt8] = [
            UInt8(code & 0xFF),
            UInt8((code >> 8) & 0xFF),
            UInt8((code >> 16) & 0xFF),
            UInt8((code >> 24) & 0xFF)
        ]
        let raw = String(bytes: bytes, encoding: .ascii)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        switch raw {
        case "h264", "avc1", "x264": return "H.264"
        case "hevc", "hvc1", "hev1", "h265": return "HEVC (H.265)"
        case "av01": return "AV1"
        case "vp90", "vp09": return "VP9"
        case "mpgv", "mp2v": return "MPEG-2"
        case "mp4a", "aac": return "AAC"
        case "a52", "ac-3", "ac3": return "AC-3"
        case "eac3", "ec-3": return "E-AC-3"
        case "dts", "dtsh": return "DTS"
        case "opus": return "Opus"
        case "mpga", "mp3": return "MP3"
        default:
            return raw.isEmpty ? "—" : raw.uppercased()
        }
    }

    static func formatBitrate(megabytesPerSecond: Float) -> String {
        guard megabytesPerSecond > 0 else { return "—" }
        // libVLC inputBitrate / demuxBitrate is reported in megabytes/sec -> convert to Mbps (* 8)
        let mbps = Double(megabytesPerSecond) * 8.0
        if mbps >= 1.0 {
            return String(format: "%.1f Mbps", mbps)
        }
        return String(format: "%.0f kbps", mbps * 1000.0)
    }

    static func formatFPS(num: UInt32, den: UInt32) -> String {
        guard num > 0, den > 0 else { return "—" }
        let fps = Double(num) / Double(den)
        guard fps > 1 && fps <= 240 else { return "—" }
        return abs(fps.rounded() - fps) < 0.05
            ? String(format: "%.0f fps", fps)
            : String(format: "%.2f fps", fps)
    }

    static func formatChannels(_ channels: Int) -> String {
        switch channels {
        case 1: return "Mono"
        case 2: return "Stereo"
        case 6: return "5.1"
        case 8: return "7.1"
        default: return channels > 0 ? "\(channels)ch" : "—"
        }
    }
}

// MARK: - Multi-View Layout

nonisolated enum MultiViewLayout: String, CaseIterable, Identifiable, Codable, Sendable {
    case sideBySide = "2 Channels"
    case mainPlusTwo = "1 + 2"
    case quad = "2×2 Quad"

    var id: String { rawValue }

    var slotCount: Int {
        switch self {
        case .sideBySide: return 2
        case .mainPlusTwo: return 3
        case .quad: return 4
        }
    }
}

// MARK: - External Subtitle Search & Downloader

nonisolated struct ExternalSubtitleResult: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let language: String
    let format: String
    let downloadURL: URL
    let source: String
}

nonisolated enum SubtitleSearchService {
    private struct OSResult: Decodable {
        let IDSubtitleFile: String?
        let SubFileName: String?
        let LanguageName: String?
        let SubFormat: String?
        let SubDownloadLink: String?
    }

    static func search(query: String, imdbID: String? = nil, languageCode: String = "all") async -> [ExternalSubtitleResult] {
        let cleanedQuery = MediaInfoParser.cleanTitleForLookup(query)
        let iso3 = iso6392Code(for: languageCode)

        // OpenSubtitles public REST lookup (returns .srt/.gz links with custom User-Agent)
        var pathParts: [String] = []
        if let imdb = imdbID?.replacingOccurrences(of: "tt", with: ""), !imdb.isEmpty {
            pathParts.append("imdbid-\(imdb)")
        } else if !cleanedQuery.isEmpty,
                  let encoded = cleanedQuery.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) {
            pathParts.append("query-\(encoded)")
        } else {
            return []
        }
        if let iso3 {
            pathParts.append("sublanguageid-\(iso3)")
        }

        let endpoint = "https://rest.opensubtitles.org/search/" + pathParts.joined(separator: "/")
        guard let url = URL(string: endpoint) else { return [] }

        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("OzOTVPlayer v1.1", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
            let rows = try JSONDecoder().decode([OSResult].self, from: data)
            return rows.prefix(20).compactMap { row in
                guard let rawLink = row.SubDownloadLink,
                      let dlURL = URL(string: rawLink) else { return nil }
                let fileName = row.SubFileName?.trimmingCharacters(in: .whitespacesAndNewlines)
                let fmt = (row.SubFormat ?? "srt").lowercased()
                return ExternalSubtitleResult(
                    id: row.IDSubtitleFile ?? rawLink,
                    title: (fileName?.isEmpty == false ? fileName! : cleanedQuery),
                    language: row.LanguageName ?? languageCode.uppercased(),
                    format: fmt,
                    downloadURL: dlURL,
                    source: "OpenSubtitles"
                )
            }
        } catch {
            return []
        }
    }

    static func downloadToTempFile(from url: URL, preferredExtension: String = "srt") async throws -> URL {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("OzOTVPlayer v1.1", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        let rawDecoded = XMLTVParser.isGzipped(data) ? (XMLTVParser.gunzip(data) ?? data) : data
        // Strip UTF-8 BOM if present so libVLC subtitle parser never misses cue #1
        let decoded: Data
        if rawDecoded.count >= 3,
           rawDecoded[rawDecoded.startIndex] == 0xEF,
           rawDecoded[rawDecoded.index(rawDecoded.startIndex, offsetBy: 1)] == 0xBB,
           rawDecoded[rawDecoded.index(rawDecoded.startIndex, offsetBy: 2)] == 0xBF {
            decoded = rawDecoded.dropFirst(3)
        } else {
            decoded = rawDecoded
        }
        let ext = preferredExtension.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let safeExt = ["srt", "vtt", "ass", "ssa", "sub"].contains(ext) ? ext : "srt"
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ozotv-sub-\(UUID().uuidString).\(safeExt)")
        try decoded.write(to: tempURL, options: .atomic)
        return tempURL
    }

    static func iso6392Code(for code: String) -> String? {
        switch code.lowercased() {
        case "en": return "eng"
        case "ar": return "ara"
        case "fr": return "fre"
        case "es": return "spa"
        case "de": return "ger"
        case "tr": return "tur"
        default: return nil
        }
    }
}

// MARK: - Xtream Account Info (max_connections / expiration)

nonisolated struct XtreamAccountInfo: Equatable, Sendable {
    var status: String
    var maxConnections: Int
    var activeConnections: Int
    var expirationDate: Date?

    private struct Envelope: Decodable {
        struct UserInfo: Decodable {
            let status: String?
            let maxConnections: String?
            let activeCons: String?
            let expDate: String?

            enum CodingKeys: String, CodingKey {
                case status
                case maxConnections = "max_connections"
                case activeCons = "active_cons"
                case expDate = "exp_date"
            }

            init(from decoder: Decoder) throws {
                let c = try decoder.container(keyedBy: CodingKeys.self)
                status = try? c.decode(String.self, forKey: .status)
                maxConnections = Self.decodeStringOrInt(c, forKey: .maxConnections)
                activeCons = Self.decodeStringOrInt(c, forKey: .activeCons)
                expDate = Self.decodeStringOrInt(c, forKey: .expDate)
            }

            private static func decodeStringOrInt(_ c: KeyedDecodingContainer<CodingKeys>, forKey key: CodingKeys) -> String? {
                if let s = try? c.decode(String.self, forKey: key) { return s }
                if let i = try? c.decode(Int.self, forKey: key) { return String(i) }
                return nil
            }
        }
        let userInfo: UserInfo?
        enum CodingKeys: String, CodingKey {
            case userInfo = "user_info"
        }
    }

    static func decode(from data: Data) -> XtreamAccountInfo? {
        guard let env = try? JSONDecoder().decode(Envelope.self, from: data),
              let info = env.userInfo else { return nil }
        let maxConn = max(Int(info.maxConnections ?? "") ?? 1, 1)
        let active = Int(info.activeCons ?? "") ?? 0
        let exp = info.expDate.flatMap(Double.init).map(Date.init(timeIntervalSince1970:))
        return XtreamAccountInfo(
            status: info.status ?? "Active",
            maxConnections: maxConn,
            activeConnections: active,
            expirationDate: exp
        )
    }
}

// MARK: - Optional Trakt.tv Scrobble Helper

nonisolated struct TraktConfig: Codable, Equatable, Sendable {
    var enabled: Bool = false
    var clientID: String = ""
    var accessToken: String = ""

    var isReady: Bool {
        enabled
            && !clientID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

nonisolated enum TraktConfigStore {
    private static let key = "ozotv.traktConfig.v1"

    static func load(defaults: UserDefaults = .standard) -> TraktConfig {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode(TraktConfig.self, from: data) else {
            return TraktConfig()
        }
        return decoded
    }

    static func save(_ config: TraktConfig, defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(config) else { return }
        defaults.set(data, forKey: key)
    }
}

nonisolated enum TraktScrobbler {
    enum Action: String, Sendable {
        case start
        case pause
        case stop
    }

    static func scrobble(
        action: Action,
        title: String,
        imdbID: String?,
        isEpisode: Bool,
        season: Int?,
        episode: Int?,
        progressPercent: Double,
        config: TraktConfig
    ) async {
        guard config.isReady else { return }
        guard let url = URL(string: "https://api.trakt.tv/scrobble/\(action.rawValue)") else { return }

        var payload: [String: Any] = [
            "progress": min(max(progressPercent, 0), 100)
        ]
        let cleanTitle = MediaInfoParser.cleanTitleForLookup(title)
        if isEpisode {
            var show: [String: Any] = ["title": cleanTitle]
            if let imdb = imdbID, !imdb.isEmpty { show["ids"] = ["imdb": imdb] }
            payload["show"] = show
            payload["episode"] = [
                "season": season ?? 1,
                "number": episode ?? 1
            ]
        } else {
            var movie: [String: Any] = ["title": cleanTitle]
            if let imdb = imdbID, !imdb.isEmpty { movie["ids"] = ["imdb": imdb] }
            payload["movie"] = movie
        }

        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return }
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("2", forHTTPHeaderField: "trakt-api-version")
        req.setValue(config.clientID.trimmingCharacters(in: .whitespacesAndNewlines), forHTTPHeaderField: "trakt-api-key")
        req.setValue("Bearer \(config.accessToken.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        _ = try? await URLSession.shared.data(for: req)
    }
}

// MARK: - Category Sort Modes & Fast A–Z Index

nonisolated enum CategorySortOrder: String, CaseIterable, Identifiable, Sendable {
    case provider = "Provider Order"
    case recentlyAdded = "Recently Added"
    case topRated = "Top Rated"
    case alphabetical = "A–Z"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .provider: return "list.bullet"
        case .recentlyAdded: return "clock.arrow.circlepath"
        case .topRated: return "star.fill"
        case .alphabetical: return "textformat.abc"
        }
    }

    func next() -> CategorySortOrder {
        let all = Self.allCases
        guard let idx = all.firstIndex(of: self) else { return .provider }
        return all[(idx + 1) % all.count]
    }

    func sort(_ items: [StreamItem]) -> [StreamItem] {
        switch self {
        case .provider:
            return items
        case .recentlyAdded:
            return items.sorted { lhs, rhs in
                let lt = lhs.addedTimestamp ?? 0
                let rt = rhs.addedTimestamp ?? 0
                if lt != rt { return lt > rt }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        case .topRated:
            return items.sorted { lhs, rhs in
                let lr = lhs.rating ?? 0
                let rr = rhs.rating ?? 0
                if lr != rr { return lr > rr }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        case .alphabetical:
            return items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    static func alphabetIndex(for sortedItems: [StreamItem]) -> [(letter: String, firstItemID: String)] {
        var seen: Set<String> = []
        var result: [(letter: String, firstItemID: String)] = []
        for item in sortedItems {
            let trimmed = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let key: String
            if let first = trimmed.first {
                let upper = String(first).uppercased()
                if upper.range(of: "^[A-Z]$", options: .regularExpression) != nil {
                    key = upper
                } else {
                    key = "#"
                }
            } else {
                key = "#"
            }
            if seen.insert(key).inserted {
                result.append((key, item.id))
            }
        }
        return result
    }
}

// MARK: - Series-Grouped Offline Downloads Helper

nonisolated struct DownloadedSeriesGroup: Identifiable, Sendable {
    var id: String
    var title: String
    var artwork: URL?
    var episodes: [DownloadedMediaItem]

    var totalBytes: Int64 {
        episodes.reduce(0) { $0 + $1.fileSizeBytes }
    }

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
    }
}

nonisolated struct GroupedDownloads: Sendable {
    var movies: [DownloadedMediaItem]
    var seriesGroups: [DownloadedSeriesGroup]
}

nonisolated enum DownloadGroupHelper {
    static func group(_ downloads: [DownloadedMediaItem]) -> GroupedDownloads {
        let movies = downloads.filter { $0.section == .movies }
        let seriesItems = downloads.filter { $0.section == .series }

        var buckets: [String: (title: String, artwork: URL?, episodes: [DownloadedMediaItem])] = [:]
        var order: [String] = []
        for ep in seriesItems {
            let key = ep.parentSeries?.id ?? "series-\(ep.item.id)"
            if buckets[key] == nil {
                order.append(key)
                buckets[key] = (
                    title: ep.parentSeries?.name ?? ep.item.name,
                    artwork: ep.parentSeries?.artwork ?? ep.item.artwork,
                    episodes: [ep]
                )
            } else {
                buckets[key]?.episodes.append(ep)
            }
        }

        let groups: [DownloadedSeriesGroup] = order.compactMap { key in
            guard let bucket = buckets[key] else { return nil }
            let sortedEps = bucket.episodes.sorted { lhs, rhs in
                let ls = Int(lhs.seasonNumber ?? "") ?? 0
                let rs = Int(rhs.seasonNumber ?? "") ?? 0
                if ls != rs { return ls < rs }
                let le = lhs.item.episodeNumber ?? 0
                let re = rhs.item.episodeNumber ?? 0
                if le != re { return le < re }
                return lhs.displayTitle.localizedStandardCompare(rhs.displayTitle) == .orderedAscending
            }
            return DownloadedSeriesGroup(id: key, title: bucket.title, artwork: bucket.artwork, episodes: sortedEps)
        }
        return GroupedDownloads(movies: movies, seriesGroups: groups)
    }
}

