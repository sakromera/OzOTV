import Compression
import CryptoKit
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

nonisolated struct XMLTVChannelDescriptor: Codable, Equatable, Hashable, Sendable {
    var id: String
    var displayNames: [String]
    var iconURLString: String?

    var primaryDisplayName: String {
        displayNames.first { !$0.isEmpty } ?? id
    }
}

nonisolated struct ParsedXMLTVFeed: Codable, Sendable {
    var programsByChannelID: [String: [EPGProgram]]
    var channels: [XMLTVChannelDescriptor]
    var supplementalChannelIDs: Set<String>? = nil
    var shiftedProgrammes: [String: [Int: [EPGProgram]]]? = nil
    var refreshAfterByChannel: [String: Date]? = nil

    var isEmpty: Bool { programsByChannelID.isEmpty }

    func needsNativeScheduleCheck(channelID: String, manualOverride: String?) -> Bool {
        let manualID = manualOverride?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return manualID != channelID && supplementalChannelIDs?.contains(channelID) == true
    }

    func programmes(channelID: String, offsetMinutes: Int) -> [EPGProgram]? {
        shiftedProgrammes?[channelID]?[offsetMinutes] ?? programsByChannelID[channelID]
    }

    func hasExpiredWindow(at reference: Date, for channelIDs: Set<String>? = nil) -> Bool {
        guard let refreshAfterByChannel else { return false }
        if let channelIDs {
            return channelIDs.contains { id in refreshAfterByChannel[id].map { $0 <= reference } ?? false }
        }
        return refreshAfterByChannel.values.contains { $0 <= reference }
    }
}

private nonisolated struct XMLTVProgrammeWindow {
    struct Key: Hashable {
        let channelID: String
        let offsetMinutes: Int

        func reference(from now: Date) -> Date {
            now.addingTimeInterval(-Double(offsetMinutes) * 60)
        }
    }

    enum Bucket: Equatable {
        case archive, schedule
    }

    struct Slot {
        let bucket: Bucket
        let index: Int
        let eviction: Bucket?
    }

    private var archive: [EPGProgram] = []
    private var schedule: [EPGProgram] = []
    private var latestStart: Date?

    var chronological: [EPGProgram] { (archive + schedule).sorted { $0.start < $1.start } }

    mutating func slot(start: Date, end: Date, now: Date, limit: Int) -> Slot? {
        guard limit > 0 else { return nil }
        latestStart = max(latestStart ?? start, start)
        let bucket: Bucket = end <= now ? .archive : .schedule
        let programmes = bucket == .archive ? archive : schedule
        func isPreferred(over programme: EPGProgram) -> Bool {
            if bucket == .archive {
                return end == programme.end ? start > programme.start : end > programme.end
            }
            return start < programme.start
        }

        var eviction: Bucket?
        if archive.count + schedule.count == limit {
            // Each side can borrow unused slots, but the archive cannot crowd out Now and Next.
            let archiveShare = limit / 3
            let canReclaim = bucket == .archive ? archive.count < archiveShare : archive.count > archiveShare
            if canReclaim {
                eviction = bucket == .archive ? .schedule : .archive
            } else {
                guard let last = programmes.last, isPreferred(over: last) else { return nil }
                eviction = bucket
            }
        }

        let index = programmes.firstIndex(where: isPreferred) ?? programmes.endIndex
        return Slot(bucket: bucket, index: index, eviction: eviction)
    }

    mutating func insert(_ programme: EPGProgram, at slot: Slot) {
        switch slot.eviction {
        case .archive: archive.removeLast()
        case .schedule: schedule.removeLast()
        case nil: break
        }
        switch slot.bucket {
        case .archive: archive.insert(programme, at: slot.index)
        case .schedule: schedule.insert(programme, at: slot.index)
        }
    }

    func missingSuccessorStart(at now: Date) -> Date? {
        guard let current = schedule.first, current.start <= now,
              let latestStart, latestStart >= current.end,
              !schedule.contains(where: { $0.start >= current.end }) else { return nil }
        return current.end
    }

    mutating func keepRepairedSuccessor(_ programme: EPGProgram) {
        guard let last = schedule.last, last.start < programme.start else { return }
        if schedule.count > 1 {
            schedule.removeLast()
        } else if !archive.isEmpty {
            archive.removeLast()
        } else {
            return
        }
        schedule.append(programme)
    }

    var expiresAt: Date? {
        guard let latestStart, let last = schedule.last, latestStart > last.start else { return nil }
        return schedule.map(\.end).max()
    }
}

nonisolated enum XMLTVParser {
    static let guideProgrammeLimit = 36

    private static func buildFeed(from delegate: XMLTVDelegate) -> ParsedXMLTVFeed {
        var sorted: [String: [EPGProgram]] = [:]
        var shifted: [String: [Int: [EPGProgram]]] = [:]
        var refreshAfter: [String: Date] = [:]
        for (key, window) in delegate.windows {
            let programmes = window.chronological
            guard !programmes.isEmpty else { continue }
            if key.offsetMinutes == 0 {
                sorted[key.channelID] = programmes
            } else {
                shifted[key.channelID, default: [:]][key.offsetMinutes] = programmes
            }
            if let expiry = window.expiresAt {
                let wallReference = expiry.addingTimeInterval(Double(key.offsetMinutes) * 60)
                refreshAfter[key.channelID] = min(refreshAfter[key.channelID] ?? wallReference, wallReference)
            }
        }
        var descriptors: [XMLTVChannelDescriptor] = []
        descriptors.reserveCapacity(sorted.count)
        var seenIDs: Set<String> = []
        for desc in delegate.channelOrder {
            guard sorted[desc]?.isEmpty == false, seenIDs.insert(desc).inserted else { continue }
            descriptors.append(
                XMLTVChannelDescriptor(
                    id: desc,
                    displayNames: delegate.displayNamesByID[desc] ?? [],
                    iconURLString: delegate.iconsByID[desc]
                )
            )
        }
        for key in sorted.keys where !seenIDs.contains(key) {
            descriptors.append(XMLTVChannelDescriptor(id: key, displayNames: [], iconURLString: nil))
        }
        return ParsedXMLTVFeed(
            programsByChannelID: sorted, channels: descriptors,
            shiftedProgrammes: shifted.isEmpty ? nil : shifted,
            refreshAfterByChannel: refreshAfter.isEmpty ? nil : refreshAfter
        )
    }

    private static func parseFeed(
        maxProgramsPerChannel: Int,
        now: Date,
        channelOffsets: [String: Set<Int>],
        makeParser: () -> XMLParser?
    ) -> ParsedXMLTVFeed {
        let empty = ParsedXMLTVFeed(programsByChannelID: [:], channels: [])
        guard maxProgramsPerChannel > 0, let parser = makeParser() else { return empty }
        let delegate = XMLTVDelegate(maxPerChannel: maxProgramsPerChannel, now: now, channelOffsets: channelOffsets)
        parser.delegate = delegate
        parser.parse()
        guard !Task.isCancelled else { return empty }

        if maxProgramsPerChannel > 1 {
            var missingStarts: [XMLTVProgrammeWindow.Key: Date] = [:]
            for (key, window) in delegate.windows {
                if let start = window.missingSuccessorStart(at: key.reference(from: now)) {
                    missingStarts[key] = start
                }
            }
            if !missingStarts.isEmpty, let repairParser = makeParser() {
                let repair = XMLTVDelegate(maxPerChannel: 1, now: now, channelOffsets: channelOffsets, minimumStarts: missingStarts)
                repairParser.delegate = repair
                repairParser.parse()
                guard !Task.isCancelled else { return empty }
                for (key, window) in repair.windows {
                    if let successor = window.chronological.first {
                        delegate.windows[key]?.keepRepairedSuccessor(successor)
                    }
                }
            }
        }
        return buildFeed(from: delegate)
    }

    /// Streams `.xml` or `.xml.gz` directly from disk in 64 KB chunks so large 50-150 MB custom XMLTV feeds never spike Apple TV RAM.
    static func parseFeed(fromFile fileURL: URL, maxProgramsPerChannel: Int = 48, now: Date = .now, channelOffsets: [String: Set<Int>] = [:]) -> ParsedXMLTVFeed {
        guard let inHandle = try? FileHandle(forReadingFrom: fileURL) else {
            return ParsedXMLTVFeed(programsByChannelID: [:], channels: [])
        }
        let header = (try? inHandle.read(upToCount: 2)) ?? Data()
        try? inHandle.close()
        guard !header.isEmpty else {
            return ParsedXMLTVFeed(programsByChannelID: [:], channels: [])
        }

        var xmlURL = fileURL
        var tempInflatedURL: URL?
        if isGzipped(header) {
            let tempURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("ozotv-epg-inflated-\(UUID().uuidString).xml")
            guard gunzipFile(source: fileURL, destination: tempURL) else {
                try? FileManager.default.removeItem(at: tempURL)
                return ParsedXMLTVFeed(programsByChannelID: [:], channels: [])
            }
            xmlURL = tempURL
            tempInflatedURL = tempURL
        }
        defer {
            if let tempInflatedURL {
                try? FileManager.default.removeItem(at: tempInflatedURL)
            }
        }

        return parseFeed(maxProgramsPerChannel: maxProgramsPerChannel, now: now, channelOffsets: channelOffsets) {
            XMLParser(contentsOf: xmlURL)
        }
    }

    static func parseFeed(data: Data, maxProgramsPerChannel: Int = 48, now: Date = .now, channelOffsets: [String: Set<Int>] = [:]) -> ParsedXMLTVFeed {
        guard !data.isEmpty else { return ParsedXMLTVFeed(programsByChannelID: [:], channels: []) }
        // Stream large gzipped archives (>1 MB compressed) through disk instead of inflating into heap RAM
        if isGzipped(data) && data.count > 1_048_576 {
            let tempGz = FileManager.default.temporaryDirectory
                .appendingPathComponent("ozotv-epg-src-\(UUID().uuidString).xml.gz")
            defer { try? FileManager.default.removeItem(at: tempGz) }
            if (try? data.write(to: tempGz, options: .atomic)) != nil {
                return parseFeed(fromFile: tempGz, maxProgramsPerChannel: maxProgramsPerChannel, now: now, channelOffsets: channelOffsets)
            }
        }
        let xmlData: Data
        if isGzipped(data) {
            guard let inflated = gunzip(data) else {
                return ParsedXMLTVFeed(programsByChannelID: [:], channels: [])
            }
            xmlData = inflated
        } else {
            xmlData = data
        }
        return parseFeed(maxProgramsPerChannel: maxProgramsPerChannel, now: now, channelOffsets: channelOffsets) {
            XMLParser(data: xmlData)
        }
    }

    static func parse(data: Data, maxProgramsPerChannel: Int = 80, now: Date = .now) -> [String: [EPGProgram]] {
        let feed = parseFeed(data: data, maxProgramsPerChannel: maxProgramsPerChannel, now: now)
        var sorted = feed.programsByChannelID
        // Index <channel><display-name> aliases so direct map lookups without SmartEPGLinker still resolve
        for ch in feed.channels {
            guard let progs = sorted[ch.id], !progs.isEmpty else { continue }
            for rawAlias in ch.displayNames {
                let lower = rawAlias.lowercased()
                if sorted[lower] == nil { sorted[lower] = progs }
                let norm = ChannelLogoCatalog.normalize(rawAlias)
                if !norm.isEmpty, sorted[norm] == nil { sorted[norm] = progs }
            }
        }
        return sorted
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

    ///Chunked file-to-file gzip inflation (~128 KB peak buffer regardless of uncompressed XMLTV size).
    static func gunzipFile(source: URL, destination: URL) -> Bool {
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        guard let inHandle = try? FileHandle(forReadingFrom: source),
              let outHandle = try? FileHandle(forWritingTo: destination) else {
            return false
        }
        defer {
            try? inHandle.close()
            try? outHandle.close()
        }

        var stream = z_stream()
        let status = inflateInit2_(&stream, 16 + MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard status == Z_OK else { return false }
        defer { inflateEnd(&stream) }

        let chunkSize = 65536
        var outBuffer = [UInt8](repeating: 0, count: chunkSize)

        while true {
            guard !Task.isCancelled, let inChunk = try? inHandle.read(upToCount: chunkSize), !inChunk.isEmpty else {
                return false
            }
            var reachedEnd = false
            var failed = false

            inChunk.withUnsafeBytes { rawIn in
                guard let inBase = rawIn.bindMemory(to: UInt8.self).baseAddress else {
                    failed = true
                    return
                }
                stream.next_in = UnsafeMutablePointer(mutating: inBase)
                stream.avail_in = uInt(inChunk.count)

                repeat {
                    let res: Int32 = outBuffer.withUnsafeMutableBufferPointer { outBuf in
                        stream.next_out = outBuf.baseAddress
                        stream.avail_out = uInt(chunkSize)
                        return inflate(&stream, Z_NO_FLUSH)
                    }
                    let produced = chunkSize - Int(stream.avail_out)
                    if produced > 0 {
                        try? outHandle.write(contentsOf: outBuffer[0..<produced])
                    }
                    if res == Z_STREAM_END {
                        reachedEnd = true
                        break
                    }
                    if res != Z_OK && res != Z_BUF_ERROR {
                        failed = true
                        break
                    }
                } while stream.avail_out == 0
            }

            if failed { return false }
            if reachedEnd { return true }
        }
    }

    private static let fallbackDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter
    }()

    static func parseDate(_ raw: String) -> Date? {
        let utf8 = raw.utf8
        var startIdx = utf8.startIndex
        while startIdx < utf8.endIndex && utf8[startIdx] <= 32 {
            startIdx = utf8.index(after: startIdx)
        }
        guard startIdx < utf8.endIndex else { return nil }
        // Fast zero-allocation pure-integer epoch conversion for standard XMLTV "yyyyMMddHHmmss [+/-HHMM]"
        var bytes: [UInt8] = []
        bytes.reserveCapacity(22)
        var cursor = startIdx
        while cursor < utf8.endIndex && bytes.count < 24 {
            bytes.append(utf8[cursor])
            cursor = utf8.index(after: cursor)
        }
        if bytes.count >= 14, bytes[0..<14].allSatisfy({ $0 >= 48 && $0 <= 57 }) {
            @inline(__always)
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
            if month >= 1 && month <= 12 && day >= 1 && day <= 31 && hour <= 23 && minute <= 59 && second <= 60 {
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
                let y = month <= 2 ? year - 1 : year
                let era = (y >= 0 ? y : y - 399) / 400
                let yoe = y - era * 400
                let mAdj = month > 2 ? month - 3 : month + 9
                let doy = (153 * mAdj + 2) / 5 + day - 1
                let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
                let daysSince1970 = era * 146097 + doe - 719468
                let epoch = Double(daysSince1970 * 86400 + hour * 3600 + minute * 60 + second - tzOffsetSeconds)
                return Date(timeIntervalSince1970: epoch)
            }
        }
        return fallbackDateFormatter.date(from: raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private final class XMLTVDelegate: NSObject, XMLParserDelegate {
        let maxPerChannel: Int
        var windows: [XMLTVProgrammeWindow.Key: XMLTVProgrammeWindow] = [:]
        var channelOrder: [String] = []
        var displayNamesByID: [String: [String]] = [:]
        var iconsByID: [String: String] = [:]

        private struct PendingProgramme {
            let channel: String
            let start: Date
            let end: Date
            let baseSlot: XMLTVProgrammeWindow.Slot?
            let shiftedSlots: [(XMLTVProgrammeWindow.Key, XMLTVProgrammeWindow.Slot)]
        }

        private var currentProgramme: PendingProgramme?
        private var currentChannelDefID: String?
        private var currentDisplayName = ""
        private var currentTitle = ""
        private var currentSubtitle = ""
        private var currentCategory = ""
        private var currentProgIcon: String?
        private var currentIsLive = false
        private var currentDesc = ""
        private var activeElement: String?
        private let now: Date
        private let cutoffPast: Date
        private let cutoffFuture: Date
        private let channelOffsets: [String: Set<Int>]
        private let minimumStarts: [XMLTVProgrammeWindow.Key: Date]?
        private let repairChannelIDs: Set<String>?

        init(maxPerChannel: Int, now: Date, channelOffsets: [String: Set<Int>], minimumStarts: [XMLTVProgrammeWindow.Key: Date]? = nil) {
            self.maxPerChannel = maxPerChannel
            self.now = now
            self.channelOffsets = channelOffsets
            self.minimumStarts = minimumStarts
            self.repairChannelIDs = minimumStarts.map { Set($0.keys.map(\.channelID)) }
            cutoffPast = now.addingTimeInterval(-7 * 86400)
            cutoffFuture = now.addingTimeInterval(3 * 86400)
        }

        private func admit(_ key: XMLTVProgrammeWindow.Key, start: Date, end: Date) -> XMLTVProgrammeWindow.Slot? {
            if let minimumStarts {
                guard let minimum = minimumStarts[key], start >= minimum else { return nil }
            }
            return windows[key, default: XMLTVProgrammeWindow()].slot(
                start: start, end: end, now: key.reference(from: now), limit: maxPerChannel
            )
        }

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            if Task.isCancelled {
                parser.abortParsing()
                return
            }
            let lower = elementName.lowercased()
            if lower == "channel" {
                if let cid = attributeDict["id"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !cid.isEmpty {
                    currentChannelDefID = cid
                    channelOrder.append(cid)
                }
            } else if let cid = currentChannelDefID, lower == "display-name" {
                _ = cid
                currentDisplayName = ""
                activeElement = "display-name"
            } else if let cid = currentChannelDefID, lower == "icon" {
                if iconsByID[cid] == nil, let src = attributeDict["src"]?.trimmingCharacters(in: .whitespacesAndNewlines), !src.isEmpty {
                    iconsByID[cid] = src
                }
            } else if lower == "programme" {
                // Skip text for entries that cannot improve the bounded window.
                if let key = attributeDict["channel"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                   !key.isEmpty,
                   repairChannelIDs?.contains(key) != false,
                   let start = attributeDict["start"].flatMap(XMLTVParser.parseDate),
                   let end = attributeDict["stop"].flatMap(XMLTVParser.parseDate),
                   end > start,
                   end >= cutoffPast,
                   start <= cutoffFuture {
                    let base = admit(.init(channelID: key, offsetMinutes: 0), start: start, end: end)
                    let shifted: [(XMLTVProgrammeWindow.Key, XMLTVProgrammeWindow.Slot)] = channelOffsets[key]?.compactMap { minutes in
                        let selection = XMLTVProgrammeWindow.Key(channelID: key, offsetMinutes: minutes)
                        guard minutes != 0, let slot = admit(selection, start: start, end: end) else { return nil }
                        return (selection, slot)
                    } ?? []
                    if base != nil || !shifted.isEmpty {
                        currentProgramme = PendingProgramme(channel: key, start: start, end: end, baseSlot: base, shiftedSlots: shifted)
                        currentTitle = ""
                        currentSubtitle = ""
                        currentCategory = ""
                        currentProgIcon = nil
                        currentIsLive = false
                        currentDesc = ""
                        return
                    }
                }
                currentProgramme = nil
            } else if currentProgramme != nil {
                if lower == "title" || lower == "desc" || lower == "sub-title" || lower == "category" {
                    activeElement = lower
                } else if lower == "icon", currentProgIcon == nil,
                          let src = attributeDict["src"]?.trimmingCharacters(in: .whitespacesAndNewlines), !src.isEmpty {
                    currentProgIcon = src
                } else if lower == "live" || lower == "premiere" {
                    currentIsLive = true
                }
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            switch activeElement {
            case "title": currentTitle += string
            case "desc": currentDesc += string
            case "sub-title": currentSubtitle += string
            case "category":
                if currentCategory.isEmpty {
                    currentCategory += string
                }
            case "display-name": currentDisplayName += string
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
            if lower == "display-name", let cid = currentChannelDefID, !cid.isEmpty {
                let rawAlias = currentDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
                if !rawAlias.isEmpty {
                    var list = displayNamesByID[cid] ?? []
                    if !list.contains(rawAlias) { list.append(rawAlias) }
                    displayNamesByID[cid] = list
                }
                currentDisplayName = ""
                activeElement = nil
            } else if lower == "channel" {
                currentChannelDefID = nil
                currentDisplayName = ""
            } else if lower == activeElement {
                activeElement = nil
            } else if lower == "programme" {
                defer {
                    currentProgramme = nil
                    currentTitle = ""
                    currentSubtitle = ""
                    currentCategory = ""
                    currentProgIcon = nil
                    currentIsLive = false
                    currentDesc = ""
                }
                guard let pending = currentProgramme else { return }
                let title = currentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { return }
                let desc = currentDesc.trimmingCharacters(in: .whitespacesAndNewlines)
                let sub = currentSubtitle.trimmingCharacters(in: .whitespacesAndNewlines)
                let cat = currentCategory.trimmingCharacters(in: .whitespacesAndNewlines)
                let liveFlag = currentIsLive
                    || title.localizedCaseInsensitiveContains("[live]")
                    || title.localizedCaseInsensitiveContains("(live)")
                    || title.localizedCaseInsensitiveContains("live:")
                let program = EPGProgram(
                    id: "\(pending.channel)-\(Int(pending.start.timeIntervalSince1970))",
                    title: title,
                    description: desc,
                    start: pending.start,
                    end: pending.end,
                    subtitle: sub.isEmpty ? nil : sub,
                    category: cat.isEmpty ? nil : cat,
                    iconURLString: currentProgIcon,
                    isLiveBroadcast: liveFlag
                )
                if let base = pending.baseSlot {
                    windows[.init(channelID: pending.channel, offsetMinutes: 0), default: XMLTVProgrammeWindow()].insert(program, at: base)
                }
                for (key, slot) in pending.shiftedSlots {
                    windows[key, default: XMLTVProgrammeWindow()].insert(program, at: slot)
                }
            }
        }
    }
}

// MARK: - Catch-Up TV / Timeshift URL Builder & EPG Channel Matching

nonisolated enum LiveChannelCleaner {
    /// Returns true for IPTV category-divider placeholder rows such as `"##### UK SPORTS #####"` or `"--- INFO ---"`.
    static func isSeparatorOrPlaceholder(_ rawName: String) -> Bool {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        if trimmed.hasPrefix("###") || trimmed.hasPrefix("===") || trimmed.hasPrefix("---") || trimmed.hasPrefix("***") || trimmed.hasPrefix("•••") {
            return true
        }
        if trimmed.hasSuffix("###") || trimmed.hasSuffix("===") || trimmed.hasSuffix("---") || trimmed.hasSuffix("***") {
            return true
        }
        let lettersAndDigits = trimmed.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.count
        return lettersAndDigits == 0
    }
}

nonisolated struct ChannelFingerprint: Equatable, Hashable, Sendable {
    var tokens: [String]
    var numbers: [String]
    var coreKey: String
    var compactKey: String
    var region: String?
    var timeshift: String?
    var audioLang: String?

    private static let tldRegionMap: [(suffix: String, region: String)] = [
        (".bein", "qa"), (".qa", "qa"), (".eg", "eg"), (".sa", "sa"), (".ae", "ae"),
        (".uk", "uk"), (".gb", "uk"), (".us", "us"), (".ca", "ca"),
        (".fr", "fr"), (".de", "de"), (".es", "es"), (".tr", "tr")
    ]

    private static let menaRegions: Set<String> = ["ar", "eg", "sa", "ae", "qa"]

    private static let arabicBrandReplacements: [(String, String)] = [
        ("القاهرة والناس", " alkahera wal nas "),
        ("التلفزيون العربي", " alaraby "),
        ("إم بي سي", " mbc "),
        ("ام بي سي", " mbc "),
        ("بي إن سبورت", " bein sports "),
        ("بي ان سبورت", " bein sports "),
        ("بي إن", " bein "),
        ("بي ان", " bein "),
        ("الكأس", " alkass "),
        ("الكاس", " alkass "),
        ("الجزيرة", " aljazeera "),
        ("العربية", " alarabiya "),
        ("العربي", " alaraby "),
        ("أبوظبي", " abu dhabi "),
        ("ابوظبي", " abu dhabi "),
        ("ابو ظبي", " abu dhabi "),
        ("سبيستون", " spacetoon "),
        ("سبيس تون", " spacetoon "),
        ("دي إم سي", " dmc "),
        ("دي ام سي", " dmc "),
        ("سي بي سي", " cbc "),
        ("النهار", " alnahar "),
        ("الحياة", " alhayat "),
        ("روتانا", " rotana "),
        ("دبي", " dubai "),
        ("مصر", " masr "),
        ("دراما", " drama "),
        ("أكشن", " action "),
        ("اكشن", " action "),
        ("سينما", " cinema "),
        ("كوميديا", " comedy "),
        ("كوميدي", " comedy "),
        ("الرياضية", " sports "),
        ("رياضية", " sports "),
        ("سبورت", " sports "),
        ("الإخبارية", " news "),
        ("الاخبارية", " news "),
        ("مباشر", " mubasher "),
        ("الوثائقية", " documentary "),
        ("أطفال", " kids "),
        ("اطفال", " kids ")
    ]

    private static let droppedWords: Set<String> = [
        "tv", "channel", "ch", "network", "net", "new", "the", "قناة",
        "hd", "fhd", "uhd", "sd", "8k", "hevc", "h265", "h264", "x265", "x264",
        "hdr", "hdr10", "dv", "atmos", "raw", "vip", "low", "lq", "hq", "p2p",
        "backup", "bk", "alt", "digital", "mono", "stereo", "fullhd", "full",
        "server", "s1", "s2", "s3", "multi", "feed",
        "uk", "gb", "gbr", "us", "usa", "ca", "can", "ar", "arab", "arabic",
        "eg", "egypt", "sa", "ksa", "saudi", "ae", "uae", "qa", "qatar", "mena",
        "fr", "de", "es", "tr", "en", "eng", "english", "french", "francais"
    ]

    // Pre-compiled static regexes so 40k+ catalog fingerprinting never recompiles ICU patterns
    private static let rxPlusShift = try! NSRegularExpression(pattern: #"\+(1|2|24)\b"#)
    private static let rxEast = try! NSRegularExpression(pattern: #"\beast\b"#)
    private static let rxWest = try! NSRegularExpression(pattern: #"\bwest\b"#)
    private static let rxRegionUK = try! NSRegularExpression(pattern: #"\b(?:uk|gb|gbr|british|sky\s*uk|freeview|freesat)\b"#)
    private static let rxRegionUS = try! NSRegularExpression(pattern: #"\b(?:us|usa|american)\b"#)
    private static let rxRegionEG = try! NSRegularExpression(pattern: #"\b(?:eg|egypt|masr|مصر)\b"#)
    private static let rxRegionSA = try! NSRegularExpression(pattern: #"\b(?:sa|ksa|saudi|shahid|ssc|سعود|شاهد)\b"#)
    private static let rxRegionAE = try! NSRegularExpression(pattern: #"\b(?:ae|uae|dubai|osn|abudhabi|abu\s*dhabi|إمارات|دبي)\b"#)
    private static let rxRegionQA = try! NSRegularExpression(pattern: #"\b(?:qa|qatar|bein|alkass|قطر|الكأس)\b"#)
    private static let rxRegionAR = try! NSRegularExpression(pattern: #"\b(?:ar|arab|arabic|mena|عرب)\b"#)
    private static let rxRegionFR = try! NSRegularExpression(pattern: #"\b(?:fr|france|french|français)\b"#)
    private static let rxRegionDE = try! NSRegularExpression(pattern: #"\b(?:de|germany|german|deutsch)\b"#)
    private static let rxRegionTR = try! NSRegularExpression(pattern: #"\b(?:tr|turkey|turkish|türk)\b"#)
    private static let rxAudioEN = try! NSRegularExpression(pattern: #"(?:^|[\s_\-\[\(\|])(?:english|eng|en)(?:$|[\s_\-\]\)\|\.])"#)
    private static let rxAudioFR = try! NSRegularExpression(pattern: #"(?:^|[\s_\-\[\(\|])(?:french|français|francais|fr)(?:$|[\s_\-\]\)\|\.])"#)
    private static let rxAudioAR = try! NSRegularExpression(pattern: #"(?:^|[\s_\-\[\(\|])(?:arabic|arab|ar)(?:$|[\s_\-\]\)\|\.])"#)
    private static let rx4KToken = try! NSRegularExpression(pattern: #"\b4k\b"#)
    private static let rx4KBein = try! NSRegularExpression(pattern: #"4k[\-_ ](?:hdr|digital)"#)
    private static let rxTldStrip = try! NSRegularExpression(
        pattern: #"\.(?:bein|eg|sa|ae|qa|uk|gb|us|ca|fr|de|es|tr|au|nz|ie|in|it|nl|be|pt|pl|ro|gr|ar|br|mx|za|tv|com|net|org)\b"#,
        options: [.caseInsensitive]
    )
    private static let rxCamel1 = try! NSRegularExpression(pattern: #"([a-z])([A-Z])"#)
    private static let rxCamel2 = try! NSRegularExpression(pattern: #"([A-Z]+)([A-Z][a-z])"#)
    private static let rxPlusStrip = try! NSRegularExpression(pattern: #"\+(?:1|2|24)\b"#)
    private static let rxMidEast = try! NSRegularExpression(pattern: #"middle\s+east"#)
    private static let rxEastWestStrip = try! NSRegularExpression(pattern: #"\b(?:east|west)\b"#)
    private static let rxPipeBox = try! NSRegularExpression(pattern: #"\|\|[^|]*\|\|"#)
    private static let rxBracketBox = try! NSRegularExpression(pattern: #"[\[\(\{][^\]\)\}]*[\]\)\}]"#)
    private static let rxLeadPrefix = try! NSRegularExpression(pattern: #"^\s*[a-z]{2,4}\s*[:|\-–—]\s*"#)
    private static let rxTechNoise = try! NSRegularExpression(
        pattern: #"(?:^|[\s_\-\.])(?:2160p|1080p|1080i|720p|576p|480p|360p|8k|4k|uhd|fhd|fullhd|hd|sd|hevc|h\.?265|h\.?264|x265|x264|hdr10\+?|hdr|dv|dolby\s*vision|atmos|50fps|60fps|25fps|30fps|\d{2,4}x\d{2,4}|raw|vip|low|lq|hq|p2p|backup|bk|digital|mono|stereo)(?=$|[\s_\-\.])"#
    )
    private static let rxLetterDigit = try! NSRegularExpression(pattern: #"([a-z\u0600-\u06FF])(\d)"#)
    private static let rxDigitLetter = try! NSRegularExpression(pattern: #"(\d)([a-z\u0600-\u06FF])"#)

    private static let phraseNormalizations: [(String, String)] = [
        (" sky sp ", " sky sports "),
        (" epl ", " premier league "),
        (" pl ", " premier league "),
        (" f1 ", " formula 1 "),
        (" nat geo ", " national geographic "),
        (" bbc one ", " bbc 1 "),
        (" bbc two ", " bbc 2 "),
        (" bbc three ", " bbc 3 "),
        (" bbc four ", " bbc 4 "),
        (" be in ", " bein "),
        (" al jazeera ", " aljazeera "),
        (" al arabiya ", " alarabiya "),
        (" al araby ", " alaraby "),
        (" al nahar ", " alnahar "),
        (" al hayat ", " alhayat "),
        (" al kahera ", " alkahera "),
        (" abu dhabi ", " abudhabi "),
        (" el ", " al ")
    ]

    @inline(__always)
    private static func matches(_ rx: NSRegularExpression, in text: String) -> Bool {
        rx.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    @inline(__always)
    private static func replace(_ rx: NSRegularExpression, in text: String, with template: String) -> String {
        rx.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    static func regionsAreCompatible(_ lhs: String?, _ rhs: String?) -> Bool {
        guard let l = lhs, let r = rhs else { return true }
        if l == r { return true }
        if menaRegions.contains(l) && menaRegions.contains(r) { return true }
        return false
    }

    static func build(rawName: String, categoryName: String? = nil, channelIDHint: String? = nil) -> ChannelFingerprint {
        let idLower = (channelIDHint ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let catLower = (categoryName ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rawTrimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawNameLower = rawTrimmed.lowercased()
        let lowerAll = "\(catLower) \(rawNameLower) \(idLower)"
        let hasArabic = MediaInfoParser.containsArabic(rawTrimmed)

        // 1. Detect timeshift (+1, +2, +24, East, West) before stripping punctuation
        var timeshift: String? = nil
        if rawTrimmed.contains("+"),
           let m = rxPlusShift.firstMatch(in: rawTrimmed, range: NSRange(rawTrimmed.startIndex..., in: rawTrimmed)),
           let r = Range(m.range, in: rawTrimmed) {
            timeshift = "+\(rawTrimmed[r].dropFirst())"
        } else if idLower.contains("+"),
                  let m = rxPlusShift.firstMatch(in: idLower, range: NSRange(idLower.startIndex..., in: idLower)),
                  let r = Range(m.range, in: idLower) {
            timeshift = "+\(idLower[r].dropFirst())"
        } else if rawNameLower.contains("east") || rawNameLower.contains("west") {
            let withoutMiddleEast = rawNameLower.replacingOccurrences(of: "middle east", with: " ")
            if matches(rxEast, in: withoutMiddleEast) {
                timeshift = "east"
            } else if matches(rxWest, in: withoutMiddleEast) {
                timeshift = "west"
            }
        }

        // 2. Detect region & audio language before stripping tags
        var region: String? = nil
        for (tld, reg) in tldRegionMap {
            if idLower.hasSuffix(tld) || rawNameLower.hasSuffix(tld) {
                region = reg
                break
            }
        }
        if region == nil {
            if matches(rxRegionUK, in: lowerAll) { region = "uk" }
            else if matches(rxRegionUS, in: lowerAll) { region = "us" }
            else if matches(rxRegionEG, in: lowerAll) { region = "eg" }
            else if matches(rxRegionSA, in: lowerAll) { region = "sa" }
            else if matches(rxRegionAE, in: lowerAll) { region = "ae" }
            else if matches(rxRegionQA, in: lowerAll) { region = "qa" }
            else if hasArabic || matches(rxRegionAR, in: lowerAll) { region = "ar" }
            else if matches(rxRegionFR, in: lowerAll) { region = "fr" }
            else if matches(rxRegionDE, in: lowerAll) { region = "de" }
            else if matches(rxRegionTR, in: lowerAll) { region = "tr" }
        }

        var audioLang: String? = nil
        let rawLower = "\(rawNameLower) \(idLower)"
        if matches(rxAudioEN, in: rawLower) {
            audioLang = "en"
        } else if matches(rxAudioFR, in: rawLower) {
            audioLang = "fr"
        } else if hasArabic || matches(rxAudioAR, in: rawLower) {
            audioLang = "ar"
        }

        // 3. Handle epgshare01 beIN 4K scraper IDs ("4K-HDR-200x200-1_AR.bein" / "4k_DIGITAL_Mono_EN.bein")
        var working = rawTrimmed
        let had4KToken = rawLower.contains("4k") && matches(rx4KToken, in: rawLower)
        if (idLower.hasSuffix(".bein") || rawNameLower.hasSuffix(".bein")),
           had4KToken,
           matches(rx4KBein, in: rawLower) {
            working = "beIN Sports 4K"
        }

        // 4. Strip TLD suffixes (.eg, .uk, .bein, etc.) and CamelCase boundaries BEFORE lowercasing
        if working.contains(".") {
            working = replace(rxTldStrip, in: working, with: " ")
        }
        working = replace(rxCamel1, in: working, with: "$1 $2")
        working = replace(rxCamel2, in: working, with: "$1 $2")

        var s = working.lowercased()

        // Remove timeshift marker so "+1" isn't confused with channel number "1"
        if s.contains("+") {
            s = replace(rxPlusStrip, in: s, with: " ")
        }
        if s.contains("east") || s.contains("west") {
            s = replace(rxMidEast, in: s, with: " mena ")
            s = replace(rxEastWestStrip, in: s, with: " ")
        }

        // Strip decorative brackets & leading country prefix ("UK | ", "AR - ", "|| VIP ||")
        if s.contains("||") {
            s = replace(rxPipeBox, in: s, with: " ")
        }
        if s.contains("[") || s.contains("(") || s.contains("{") {
            s = replace(rxBracketBox, in: s, with: " ")
        }
        s = replace(rxLeadPrefix, in: s, with: " ")

        // Strip technical/resolution/codec tokens BEFORE letter-digit splitting so "1080p"/"h265"/"200x200"/"50fps" never leak numbers
        s = replace(rxTechNoise, in: s, with: " ")

        // Apply Arabic brand transliterations only when Arabic characters are present
        if hasArabic {
            for (ar, lat) in arabicBrandReplacements {
                if s.contains(ar) {
                    s = s.replacingOccurrences(of: ar, with: lat)
                }
            }
        }

        // Replace non-alphanumerics with spaces and split letter <-> digit boundaries ("sports1" -> "sports 1", "mbc3" -> "mbc 3")
        let alnumChars = s.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        s = String(alnumChars)
        s = replace(rxLetterDigit, in: s, with: "$1 $2")
        s = replace(rxDigitLetter, in: s, with: "$1 $2")

        // Expand common broadcast abbreviations & number words
        s = " \(s) "
        for (src, dst) in phraseNormalizations {
            if s.contains(src) {
                s = s.replacingOccurrences(of: src, with: dst)
            }
        }

        var rawTokens = s.split(separator: " ").map(String.init)
        // Normalize "sport" -> "sports", strip leading zeros on numbers ("05" -> "5"), drop filler words
        var finalTokens: [String] = []
        var numbers: [String] = []
        for tok in rawTokens {
            var clean = tok
            if clean == "sport" { clean = "sports" }
            if clean.allSatisfy(\.isNumber) {
                let stripped = String(clean.drop(while: { $0 == "0" }))
                clean = stripped.isEmpty ? "0" : stripped
                finalTokens.append(clean)
                numbers.append(clean)
                continue
            }
            if droppedWords.contains(clean) { continue }
            finalTokens.append(clean)
        }

        // Preserve dedicated "4K" channel identity when no number exists (e.g. "beIN 4K" / "beIN Sports 4K")
        if had4KToken && numbers.isEmpty && (finalTokens == ["bein"] || finalTokens == ["bein", "sports"] || finalTokens == ["sky", "sports"]) {
            if finalTokens == ["bein", "sports"] { finalTokens = ["bein"] }
            finalTokens.append("4k")
            numbers.append("4k")
        }

        rawTokens.removeAll(keepingCapacity: false)
        let coreKey = finalTokens.joined(separator: " ")
        let compactKey = finalTokens.joined()
        return ChannelFingerprint(
            tokens: finalTokens,
            numbers: numbers,
            coreKey: coreKey,
            compactKey: compactKey,
            region: region,
            timeshift: timeshift,
            audioLang: audioLang
        )
    }
}

nonisolated struct PublicEPGPack: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let url: URL
}

nonisolated struct TVGuideOptions: Equatable, Sendable {
    struct Source: Equatable, Sendable {
        let url: URL
        let isSupplemental: Bool
    }

    var isEnabled = false
    var publicPackIDs: Set<String> = []
    var manualChannelIDs: [String: String] = [:]

    static func load(providerID: String, defaults: UserDefaults = .standard) -> Self {
        let key = "ozotv.tvGuide.v1.\(providerID)"
        return Self(
            isEnabled: defaults.bool(forKey: "\(key).enabled"),
            publicPackIDs: Set(defaults.stringArray(forKey: "\(key).packs") ?? []),
            manualChannelIDs: defaults.dictionary(forKey: "\(key).matches") as? [String: String] ?? [:]
        )
    }

    func save(providerID: String, defaults: UserDefaults = .standard) {
        let key = "ozotv.tvGuide.v1.\(providerID)"
        defaults.set(isEnabled, forKey: "\(key).enabled")
        defaults.set(publicPackIDs.sorted(), forKey: "\(key).packs")
        defaults.set(manualChannelIDs, forKey: "\(key).matches")
    }

    var selectedPacks: [PublicEPGPack] {
        PublicEPGPackCatalog.allPacks.filter { publicPackIDs.contains($0.id) }
    }

    func sources(for credentials: ProviderCredentials, embeddedURL: URL?) -> [Source] {
        guard isEnabled else { return [] }
        let clean = credentials.normalized
        let primary: [URL]
        if !clean.xmltvURL.isEmpty {
            primary = PublicEPGPackCatalog.parseCustomURLs(from: clean.xmltvURL)
        } else if clean.isM3U, let embeddedURL, ["http", "https"].contains(embeddedURL.scheme?.lowercased() ?? "") {
            primary = [embeddedURL]
        } else {
            primary = EPGChannelMatcher.xtreamXMLTVURL(for: clean).map { [$0] } ?? []
        }
        let sources = primary.map { Source(url: $0, isSupplemental: false) }
            + selectedPacks.map { Source(url: $0.url, isSupplemental: true) }
        var seen: Set<URL> = []
        return sources.filter { seen.insert($0.url).inserted }
    }

    static func cacheSignature(providerID: String, sources: [Source], offsetSignature: String = "") -> String {
        // Do not reuse a cache built with fuzzy matches or implicit public feeds.
        let input = ([providerID, offsetSignature] + sources.map { "\($0.isSupplemental):\($0.url.absoluteString)" }).joined(separator: "\n")
        let digest = SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
        return "tv-verified-1|\(digest)"
    }
}

nonisolated enum PublicEPGPackCatalog {
    static let allPacks: [PublicEPGPack] = [
        PublicEPGPack(id: "bein-sports", title: "beIN Sports & Alkass", url: URL(string: "https://epgshare01.online/epgshare01/epg_ripper_BEIN1.xml.gz")!),
        PublicEPGPack(id: "aljazeera", title: "Al Jazeera Network", url: URL(string: "https://epgshare01.online/epgshare01/epg_ripper_ALJAZEERA1.xml.gz")!),
        PublicEPGPack(id: "saudi-mbc", title: "Saudi · MBC · Shahid", url: URL(string: "https://epgshare01.online/epgshare01/epg_ripper_SA2.xml.gz")!),
        PublicEPGPack(id: "egypt-mena", title: "Egypt & MENA", url: URL(string: "https://www.open-epg.com/files/egypt.xml.gz")!),
        PublicEPGPack(id: "uae-osn", title: "UAE · OSN · Dubai", url: URL(string: "https://epgshare01.online/epgshare01/epg_ripper_AE1.xml.gz")!),
        PublicEPGPack(id: "qatar", title: "Qatar TV", url: URL(string: "https://www.open-epg.com/files/qatar.xml.gz")!),
        PublicEPGPack(id: "uk", title: "UK · Sky · TNT · BBC", url: URL(string: "https://epgshare01.online/epgshare01/epg_ripper_UK1.xml.gz")!),
        PublicEPGPack(id: "us-sports", title: "US Sports", url: URL(string: "https://epgshare01.online/epgshare01/epg_ripper_US_SPORTS1.xml.gz")!),
        PublicEPGPack(id: "us-main", title: "US Networks", url: URL(string: "https://epgshare01.online/epgshare01/epg_ripper_US2.xml.gz")!),
        PublicEPGPack(id: "france", title: "France TV", url: URL(string: "https://epg.pw/xmltv/epg_FR.xml.gz")!),
        PublicEPGPack(id: "germany", title: "Germany TV", url: URL(string: "https://epg.pw/xmltv/epg_DE.xml.gz")!),
        PublicEPGPack(id: "turkey", title: "Turkey TV", url: URL(string: "https://epgshare01.online/epgshare01/epg_ripper_TR1.xml.gz")!)
    ]

    /// Extracts one or more custom XMLTV URLs (supporting comma, semicolon, or whitespace separation).
    static func parseCustomURLs(from raw: String) -> [URL] {
        raw.components(separatedBy: CharacterSet(charactersIn: ",;\n\t "))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .compactMap(URL.init(string:))
            .filter { ["http", "https"].contains($0.scheme?.lowercased() ?? "") }
    }

    /// Selects lightweight public regional/sports `.xml.gz` packs matching the user's Live categories & language preferences.
    static func recommendedPacks(
        liveCategories: [ProviderCategory],
        sampleLiveItems: [StreamItem] = [],
        preferredLanguages: [String] = [],
        maxPacks: Int = 7
    ) -> [PublicEPGPack] {
        let catHay = (
            liveCategories.map { $0.name.lowercased() }
            + sampleLiveItems.prefix(250).map { $0.name.lowercased() }
        ).joined(separator: " ")
        let langSet = Set(preferredLanguages.map { $0.lowercased() })

        var pickedIDs: [String] = []
        func add(_ id: String) {
            if !pickedIDs.contains(id) { pickedIDs.append(id) }
        }

        let hasArabicOrMENA = langSet.contains("ar")
            || ["arab", "bein", "mbc", "osn", "shahid", "rotana", "egypt", "saudi", "uae", "dubai", "qatar", "alkass", "عرب", "مصر", "شاهد"].contains(where: { catHay.contains($0) })
        let hasSports = ["sport", "bein", "espn", "sky sport", "tnt", "dazn", "premier", "football", "nba", "ufc", "رياض"].contains(where: { catHay.contains($0) })
        let hasUK = ["uk", "british", "sky", "bbc", "itv", "tnt"].contains(where: { catHay.contains($0) })
        let hasUS = langSet.contains("en") || ["us", "usa", "espn", "cnn", "hbo", "nbc", "cbs", "abc", "fox"].contains(where: { catHay.contains($0) })

        if hasSports || hasArabicOrMENA {
            add("bein-sports")
        }
        if hasArabicOrMENA {
            add("aljazeera")
            add("saudi-mbc")
            add("egypt-mena")
            add("uae-osn")
        }
        if hasUK || hasSports {
            add("uk")
        }
        if hasSports || hasUS {
            add("us-sports")
        }
        if hasUS {
            add("us-main")
        }
        if langSet.contains("fr") || catHay.contains("fran") { add("france") }
        if langSet.contains("de") || catHay.contains("german") || catHay.contains("deutsch") { add("germany") }
        if langSet.contains("tr") || catHay.contains("turk") || catHay.contains("türk") { add("turkey") }

        if pickedIDs.isEmpty {
            pickedIDs = ["bein-sports", "uk", "us-sports", "us-main"]
        }

        let byID = Dictionary(uniqueKeysWithValues: allPacks.map { ($0.id, $0) })
        return Array(pickedIDs.compactMap { byID[$0] }.prefix(maxPacks))
    }

    /// Resolves explicit user-selected packs when configured, otherwise falls back to `recommendedPacks`.
    static func effectivePacks(
        liveCategories: [ProviderCategory],
        sampleLiveItems: [StreamItem] = [],
        preferredLanguages: [String] = [],
        selectedPackIDs: Set<String> = PublicEPGPackSelectionStore.loadSelectedIDs()
    ) -> [PublicEPGPack] {
        if !selectedPackIDs.isEmpty {
            let explicit = allPacks.filter { selectedPackIDs.contains($0.id) }
            if !explicit.isEmpty { return explicit }
        }
        return recommendedPacks(
            liveCategories: liveCategories,
            sampleLiveItems: sampleLiveItems,
            preferredLanguages: preferredLanguages
        )
    }
}

nonisolated enum PublicEPGPackSelectionStore {
    private static let key = "ozotv.selectedEPGPacks.v1"

    /// Empty set means "Auto-Detect from catalog & language".
    static func loadSelectedIDs(
        defaults: UserDefaults = .standard,
        cloud: NSUbiquitousKeyValueStore? = .default
    ) -> Set<String> {
        if let cloudArr = cloud?.array(forKey: key) as? [String], !cloudArr.isEmpty {
            defaults.set(cloudArr, forKey: key)
            return Set(cloudArr)
        }
        let local = (defaults.array(forKey: key) as? [String]) ?? []
        return Set(local)
    }

    static func saveSelectedIDs(
        _ ids: Set<String>,
        defaults: UserDefaults = .standard,
        cloud: NSUbiquitousKeyValueStore? = .default
    ) {
        let sorted = ids.sorted()
        defaults.set(sorted, forKey: key)
        ManualEPGOverrideStore.touchConfigUpdatedAt(defaults: defaults)
        cloud?.set(sorted, forKey: key)
        cloud?.synchronize()
    }
}

nonisolated enum ManualEPGOverrideStore {
    private static let key = "ozotv.manualEPGOverrides.v1"
    private static let offsetsKey = "ozotv.channelEPGOffsets.v1"
    private static let configUpdatedAtKey = "ozotv.epgConfig.updatedAt.v1"

    static func configUpdatedAt(defaults: UserDefaults = .standard) -> Date {
        (defaults.object(forKey: configUpdatedAtKey) as? Date) ?? .distantPast
    }

    static func setConfigUpdatedAt(_ date: Date, defaults: UserDefaults = .standard) {
        defaults.set(date, forKey: configUpdatedAtKey)
    }

    static func touchConfigUpdatedAt(defaults: UserDefaults = .standard) {
        defaults.set(Date.now, forKey: configUpdatedAtKey)
    }

    /// Builds a fingerprint key shared by `4K`/`UHD`/`FHD`/`HD`/`SD`/`Backup` sibling streams of the exact same channel, region, audio track, and timeshift.
    static func siblingGroupKey(for item: StreamItem, categoryName: String? = nil) -> String? {
        guard !LiveChannelCleaner.isSeparatorOrPlaceholder(item.name) else { return nil }
        let fp = ChannelFingerprint.build(rawName: item.name, categoryName: categoryName, channelIDHint: nil)
        guard !fp.compactKey.isEmpty else { return nil }
        return "grp:\(fp.compactKey)|\(fp.numbers.joined(separator: ","))|\(fp.region ?? "")|\(fp.timeshift ?? "")|\(fp.audioLang ?? "")"
    }

    static func load(
        defaults: UserDefaults = .standard,
        cloud: NSUbiquitousKeyValueStore? = .default
    ) -> [String: String] {
        var merged: [String: String] = [:]
        if let cloudData = cloud?.data(forKey: key),
           let cloudDecoded = try? JSONDecoder().decode([String: String].self, from: cloudData) {
            merged.merge(cloudDecoded) { _, new in new }
        }
        if let localData = defaults.data(forKey: key),
           let localDecoded = try? JSONDecoder().decode([String: String].self, from: localData) {
            merged.merge(localDecoded) { _, local in local }
        }
        return merged
    }

    static func save(
        _ overrides: [String: String],
        defaults: UserDefaults = .standard,
        cloud: NSUbiquitousKeyValueStore? = .default
    ) {
        guard let data = try? JSONEncoder().encode(overrides) else { return }
        defaults.set(data, forKey: key)
        touchConfigUpdatedAt(defaults: defaults)
        cloud?.set(data, forKey: key)
        cloud?.synchronize()
    }

    static func setOverride(
        streamID: String,
        siblingKey: String? = nil,
        epgChannelID: String?,
        defaults: UserDefaults = .standard,
        cloud: NSUbiquitousKeyValueStore? = .default
    ) -> [String: String] {
        var map = load(defaults: defaults, cloud: cloud)
        if let epgChannelID, !epgChannelID.isEmpty {
            map[streamID] = epgChannelID
            if let siblingKey, !siblingKey.isEmpty {
                map[siblingKey] = epgChannelID
            }
        } else {
            map.removeValue(forKey: streamID)
            if let siblingKey, !siblingKey.isEmpty {
                map.removeValue(forKey: siblingKey)
            }
        }
        save(map, defaults: defaults, cloud: cloud)
        return map
    }

    static func resolveOverride(
        for item: StreamItem,
        categoryName: String? = nil,
        in overrides: [String: String]
    ) -> String? {
        guard !overrides.isEmpty else { return nil }
        if let direct = overrides[item.id], !direct.isEmpty {
            return direct
        }
        guard overrides.keys.contains(where: { $0.hasPrefix("grp:") }) else { return nil }
        if let sibKey = siblingGroupKey(for: item, categoryName: categoryName),
           let sib = overrides[sibKey], !sib.isEmpty {
            return sib
        }
        return nil
    }

    // MARK: Per-Channel / Sibling-Group Time-Shift Offsets (in minutes)

    static func loadOffsets(
        defaults: UserDefaults = .standard,
        cloud: NSUbiquitousKeyValueStore? = .default
    ) -> [String: Int] {
        var merged: [String: Int] = [:]
        if let cloudData = cloud?.data(forKey: offsetsKey),
           let cloudDecoded = try? JSONDecoder().decode([String: Int].self, from: cloudData) {
            merged.merge(cloudDecoded) { _, new in new }
        }
        if let localData = defaults.data(forKey: offsetsKey),
           let localDecoded = try? JSONDecoder().decode([String: Int].self, from: localData) {
            merged.merge(localDecoded) { _, local in local }
        }
        return merged
    }

    static func saveOffsets(
        _ offsets: [String: Int],
        defaults: UserDefaults = .standard,
        cloud: NSUbiquitousKeyValueStore? = .default
    ) {
        guard let data = try? JSONEncoder().encode(offsets) else { return }
        defaults.set(data, forKey: offsetsKey)
        touchConfigUpdatedAt(defaults: defaults)
        cloud?.set(data, forKey: offsetsKey)
        cloud?.synchronize()
    }

    static func setChannelOffset(
        streamID: String,
        siblingKey: String? = nil,
        minutes: Int,
        defaults: UserDefaults = .standard,
        cloud: NSUbiquitousKeyValueStore? = .default
    ) -> [String: Int] {
        var map = loadOffsets(defaults: defaults, cloud: cloud)
        if minutes != 0 {
            map[streamID] = minutes
            if let siblingKey, !siblingKey.isEmpty {
                map[siblingKey] = minutes
            }
        } else {
            map.removeValue(forKey: streamID)
            if let siblingKey, !siblingKey.isEmpty {
                map.removeValue(forKey: siblingKey)
            }
        }
        saveOffsets(map, defaults: defaults, cloud: cloud)
        return map
    }

    static func resolveOffset(
        for item: StreamItem,
        categoryName: String? = nil,
        in offsets: [String: Int]
    ) -> Int {
        guard !offsets.isEmpty else { return 0 }
        if let direct = offsets[item.id] { return direct }
        guard offsets.keys.contains(where: { $0.hasPrefix("grp:") }) else { return 0 }
        if let sibKey = siblingGroupKey(for: item, categoryName: categoryName),
           let sib = offsets[sibKey] {
            return sib
        }
        return 0
    }

    /// Removes provider-scoped direct `streamID` EPG overrides & offsets while keeping name-based `grp:` sibling keys intact.
    /// Returns the number of direct provider keys removed.
    @discardableResult
    static func stripProviderDirectKeys(
        defaults: UserDefaults = .standard,
        cloud: NSUbiquitousKeyValueStore? = .default
    ) -> Int {
        let overrides = load(defaults: defaults, cloud: cloud)
        let keptOverrides = overrides.filter { $0.key.hasPrefix("grp:") }
        let removedOverrides = overrides.count - keptOverrides.count
        if removedOverrides > 0 {
            save(keptOverrides, defaults: defaults, cloud: cloud)
        }

        let offsets = loadOffsets(defaults: defaults, cloud: cloud)
        let keptOffsets = offsets.filter { $0.key.hasPrefix("grp:") }
        let removedOffsets = offsets.count - keptOffsets.count
        if removedOffsets > 0 {
            saveOffsets(keptOffsets, defaults: defaults, cloud: cloud)
        }
        return removedOverrides + removedOffsets
    }
}

nonisolated struct SmartEPGDiskSnapshot: Codable, Sendable {
    var savedAt: Date
    var packSignature: String
    var feed: ParsedXMLTVFeed
    var windowVersion: Int? = nil
}

nonisolated enum SmartEPGDiskCache {
    private static let fileName = "ozotv-smart-epg-v2.json"
    private static let windowVersion = 1
    static let ttlSeconds: TimeInterval = 12 * 3600

    static func loadWithMetadata(
        expectedSignature: String,
        directory: URL? = nil,
        now: Date = .now,
        scheduleReference: Date? = nil,
        guideChannelIDs: Set<String>? = nil
    ) -> (feed: ParsedXMLTVFeed, savedAt: Date)? {
        let base = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        guard let url = base?.appendingPathComponent(fileName),
              let data = try? Data(contentsOf: url),
              let snap = try? JSONDecoder().decode(SmartEPGDiskSnapshot.self, from: data),
              snap.windowVersion == windowVersion,
              snap.packSignature == expectedSignature,
              now.timeIntervalSince(snap.savedAt) < ttlSeconds,
              !snap.feed.hasExpiredWindow(at: scheduleReference ?? now, for: guideChannelIDs),
              !snap.feed.isEmpty else {
            return nil
        }
        return (snap.feed, snap.savedAt)
    }

    static func load(expectedSignature: String, directory: URL? = nil, now: Date = .now) -> ParsedXMLTVFeed? {
        loadWithMetadata(expectedSignature: expectedSignature, directory: directory, now: now)?.feed
    }

    static func save(feed: ParsedXMLTVFeed, signature: String, directory: URL? = nil, now: Date = .now, scheduleReference: Date? = nil) {
        guard !feed.isEmpty else { return }
        let base = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        guard let url = base?.appendingPathComponent(fileName) else { return }
        // Prune cached window to [-12h, +36h] and max 36 entries/channel so disk cache stays compact (~1-3 MB)
        let reference = scheduleReference ?? now
        var refreshAfter = feed.refreshAfterByChannel ?? [:]
        func prune(_ progs: [EPGProgram], id: String, offset: Int) -> [EPGProgram] {
            let anchor = reference.addingTimeInterval(-Double(offset) * 60)
            let minEnd = anchor.addingTimeInterval(-12 * 3600)
            let maxStart = anchor.addingTimeInterval(36 * 3600)
            let inWindow = progs.filter { $0.end >= minEnd && $0.start <= maxStart }
            let limit = XMLTVParser.guideProgrammeLimit
            guard inWindow.count > limit else { return inWindow }
            var window = XMLTVProgrammeWindow()
            for programme in inWindow {
                if let slot = window.slot(start: programme.start, end: programme.end, now: anchor, limit: limit) {
                    window.insert(programme, at: slot)
                }
            }
            if let cutoff = window.missingSuccessorStart(at: anchor),
               let next = inWindow.filter({ $0.start >= cutoff }).min(by: { $0.start < $1.start }) {
                window.keepRepairedSuccessor(next)
            }
            if let expiration = window.expiresAt {
                let wallReference = expiration.addingTimeInterval(Double(offset) * 60)
                refreshAfter[id] = min(refreshAfter[id] ?? wallReference, wallReference)
            }
            return window.chronological
        }

        var prunedPrograms: [String: [EPGProgram]] = [:]
        var prunedShifts: [String: [Int: [EPGProgram]]] = [:]
        for (id, programmes) in feed.programsByChannelID {
            let kept = prune(programmes, id: id, offset: 0)
            if !kept.isEmpty {
                prunedPrograms[id] = kept
                for (offset, alternative) in feed.shiftedProgrammes?[id] ?? [:] {
                    let shifted = prune(alternative, id: id, offset: offset)
                    if !shifted.isEmpty { prunedShifts[id, default: [:]][offset] = shifted }
                }
            }
        }
        let prunedChannels = feed.channels.filter { prunedPrograms[$0.id] != nil }
        let snapshot = SmartEPGDiskSnapshot(
            savedAt: now,
            packSignature: signature,
            feed: ParsedXMLTVFeed(
                programsByChannelID: prunedPrograms,
                channels: prunedChannels,
                supplementalChannelIDs: feed.supplementalChannelIDs?.intersection(prunedPrograms.keys),
                shiftedProgrammes: prunedShifts.isEmpty ? nil : prunedShifts,
                refreshAfterByChannel: refreshAfter.filter { prunedPrograms[$0.key] != nil }
            ),
            windowVersion: windowVersion
        )
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

nonisolated enum SmartEPGLinker {
    private struct IndexedCandidate: Sendable {
        let epgID: String
        let baseID: String
        let fingerprint: ChannelFingerprint
    }

    /// Merges multiple `ParsedXMLTVFeed` packs, preferring the feed with richer schedule coverage on ID collisions.
    static func mergeFeeds(_ feeds: [ParsedXMLTVFeed], preserveSourcePriority: Bool = false) -> ParsedXMLTVFeed {
        var mergedPrograms: [String: [EPGProgram]] = [:]
        var supplementalIDs: Set<String> = []
        var shifted: [String: [Int: [EPGProgram]]] = [:]
        var refreshAfter: [String: Date] = [:]
        var descriptorsByID: [String: XMLTVChannelDescriptor] = [:]
        var order: [String] = []

        for feed in feeds {
            for (cid, progs) in feed.programsByChannelID where !progs.isEmpty {
                if let existing = mergedPrograms[cid], preserveSourcePriority || progs.count <= existing.count {
                    continue
                }
                mergedPrograms[cid] = progs
                shifted[cid] = feed.shiftedProgrammes?[cid]
                refreshAfter[cid] = feed.refreshAfterByChannel?[cid]
                if feed.supplementalChannelIDs?.contains(cid) == true {
                    supplementalIDs.insert(cid)
                } else {
                    supplementalIDs.remove(cid)
                }
            }
            for ch in feed.channels {
                if var existing = descriptorsByID[ch.id] {
                    if preserveSourcePriority { continue }
                    for dn in ch.displayNames where !existing.displayNames.contains(dn) {
                        existing.displayNames.append(dn)
                    }
                    if existing.iconURLString == nil { existing.iconURLString = ch.iconURLString }
                    descriptorsByID[ch.id] = existing
                } else {
                    descriptorsByID[ch.id] = ch
                    order.append(ch.id)
                }
            }
        }
        let finalChannels = order.compactMap { id -> XMLTVChannelDescriptor? in
            guard mergedPrograms[id] != nil else { return nil }
            return descriptorsByID[id]
        }
        return ParsedXMLTVFeed(
            programsByChannelID: mergedPrograms,
            channels: finalChannels,
            supplementalChannelIDs: supplementalIDs.isEmpty ? nil : supplementalIDs,
            shiftedProgrammes: shifted.isEmpty ? nil : shifted,
            refreshAfterByChannel: refreshAfter.isEmpty ? nil : refreshAfter
        )
    }

    static func exactChannelID(
        for item: StreamItem,
        in programs: [String: [EPGProgram]],
        manualOverride: String? = nil
    ) -> String? {
        func availableID(_ raw: String?) -> String? {
            guard let id = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                  programs[id]?.isEmpty == false else { return nil }
            return id
        }
        return availableID(manualOverride) ?? availableID(item.epgChannelID)
    }

    static func linkExactChannels(
        _ streams: [StreamItem],
        in feed: ParsedXMLTVFeed,
        manualOverrides: [String: String]
    ) -> [String: String] {
        var links: [String: String] = [:]
        for stream in streams {
            if let id = exactChannelID(for: stream, in: feed.programsByChannelID, manualOverride: manualOverrides[stream.id]),
               !LiveChannelCleaner.isSeparatorOrPlaceholder(stream.name) {
                links[stream.id] = id
            }
        }
        return links
    }

    /// Links an entire Live TV catalog (`stream.id -> epgChannelID`) in a single fast background pass.
    static func linkCatalog(
        streams: [StreamItem],
        categories: [ProviderCategory],
        feed: ParsedXMLTVFeed,
        iptvOrgAliases: [String: String] = [:],
        manualOverrides: [String: String] = [:]
    ) -> [String: String] {
        guard !streams.isEmpty, !feed.programsByChannelID.isEmpty else { return manualOverrides }

        let catMap = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.name) })
        let exactIDSet = Set(feed.programsByChannelID.keys)
        var byBaseID: [String: [String]] = [:]
        var byCompactKey: [String: [IndexedCandidate]] = [:]
        var byToken: [String: [Int]] = [:]
        var allCandidates: [IndexedCandidate] = []
        allCandidates.reserveCapacity(feed.channels.count * 2)

        func registerCandidate(epgID: String, rawLabel: String) {
            let fp = ChannelFingerprint.build(rawName: rawLabel, categoryName: nil, channelIDHint: epgID)
            guard !fp.compactKey.isEmpty else { return }
            let baseID = epgID.split(separator: ".").first.map(String.init) ?? epgID
            let cand = IndexedCandidate(epgID: epgID, baseID: baseID, fingerprint: fp)
            let idx = allCandidates.count
            allCandidates.append(cand)
            byCompactKey[fp.compactKey, default: []].append(cand)
            for tok in Set(fp.tokens) where tok.count >= 3 && !tok.allSatisfy(\.isNumber) {
                byToken[tok, default: []].append(idx)
            }
        }

        for ch in feed.channels where exactIDSet.contains(ch.id) {
            let baseID = ch.id.split(separator: ".").first.map(String.init) ?? ch.id
            byBaseID[baseID, default: []].append(ch.id)
            registerCandidate(epgID: ch.id, rawLabel: ch.id)
            for dn in ch.displayNames {
                registerCandidate(epgID: ch.id, rawLabel: dn)
            }
        }
        // Also index any programme channel keys that had no <channel> header
        let coveredIDs = Set(feed.channels.map(\.id))
        for orphanID in exactIDSet where !coveredIDs.contains(orphanID) {
            let baseID = orphanID.split(separator: ".").first.map(String.init) ?? orphanID
            byBaseID[baseID, default: []].append(orphanID)
            registerCandidate(epgID: orphanID, rawLabel: orphanID)
        }

        func scoreCompatibility(streamFP: ChannelFingerprint, cand: IndexedCandidate, aliasTargetID: String?) -> Int {
            // Hard locks: channel numbers and timeshift (+1/+2/East/West) must NEVER mismatch
            guard streamFP.numbers == cand.fingerprint.numbers else { return Int.min }
            guard streamFP.timeshift == cand.fingerprint.timeshift else { return Int.min }

            var score = 100
            if let aliasTargetID {
                if cand.epgID == aliasTargetID {
                    score += 55
                } else {
                    let aliasBase = aliasTargetID.split(separator: ".").first.map(String.init) ?? aliasTargetID
                    if cand.baseID == aliasBase { score += 35 }
                }
            }
            if let sReg = streamFP.region, let cReg = cand.fingerprint.region {
                if sReg == cReg {
                    score += 35
                } else if ChannelFingerprint.regionsAreCompatible(sReg, cReg) {
                    score += 18
                } else {
                    score -= 30
                }
            }
            if let sLang = streamFP.audioLang, let cLang = cand.fingerprint.audioLang {
                score += (sLang == cLang) ? 24 : -18
            } else if streamFP.audioLang == nil, cand.fingerprint.audioLang == "ar", streamFP.region == "ar" {
                score += 10
            }
            return score
        }

        var linked: [String: String] = [:]
        linked.reserveCapacity(streams.count)

        for stream in streams {
            let catName = stream.categoryID.flatMap { catMap[$0] }
            if let manual = ManualEPGOverrideStore.resolveOverride(for: stream, categoryName: catName, in: manualOverrides),
               exactIDSet.contains(manual) {
                linked[stream.id] = manual
                continue
            }
            guard !LiveChannelCleaner.isSeparatorOrPlaceholder(stream.name) else { continue }

            // Pass 1: Direct provider epg_channel_id
            if let rawEpgID = stream.epgChannelID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !rawEpgID.isEmpty {
                if exactIDSet.contains(rawEpgID) {
                    linked[stream.id] = rawEpgID
                    continue
                }
                let base = rawEpgID.split(separator: ".").first.map(String.init) ?? rawEpgID
                if let baseHits = byBaseID[base], baseHits.count == 1 {
                    linked[stream.id] = baseHits[0]
                    continue
                }
            }

            let streamFP = ChannelFingerprint.build(
                rawName: stream.name,
                categoryName: catName,
                channelIDHint: stream.epgChannelID
            )
            guard !streamFP.compactKey.isEmpty else { continue }

            // Resolve iptv-org alias target ID if available (bridges Arabic <-> English & brand synonyms)
            let aliasTargetID: String? = iptvOrgAliases[streamFP.coreKey]
                ?? iptvOrgAliases[streamFP.compactKey]
                ?? iptvOrgAliases[ChannelLogoCatalog.normalize(stream.name)]

            if let aliasTargetID, exactIDSet.contains(aliasTargetID), streamFP.timeshift == nil {
                linked[stream.id] = aliasTargetID
                continue
            }

            // Pass 2: Exact compactKey match (+ alias-bridged compactKey) with region/timeshift/language scoring
            var pool = byCompactKey[streamFP.compactKey] ?? []
            if let aliasTargetID {
                let aliasFP = ChannelFingerprint.build(rawName: aliasTargetID, channelIDHint: aliasTargetID)
                if !aliasFP.compactKey.isEmpty, aliasFP.compactKey != streamFP.compactKey {
                    pool.append(contentsOf: byCompactKey[aliasFP.compactKey] ?? [])
                }
            }

            if !pool.isEmpty {
                var bestID: String?
                var bestScore = Int.min
                for cand in pool {
                    let sc = scoreCompatibility(streamFP: streamFP, cand: cand, aliasTargetID: aliasTargetID)
                    if sc > bestScore {
                        bestScore = sc
                        bestID = cand.epgID
                    }
                }
                if let bestID, bestScore >= 75 {
                    linked[stream.id] = bestID
                    continue
                }
            }

            // Pass 3: High-confidence token-Jaccard match with strict number + timeshift + compatible-region lock
            guard streamFP.tokens.count >= 2 else { continue }
            var candidateCounts: [Int: Int] = [:]
            let nonNumStreamTokens = Set(streamFP.tokens.filter { !$0.allSatisfy(\.isNumber) && $0 != "sports" })
            guard !nonNumStreamTokens.isEmpty else { continue }

            for tok in nonNumStreamTokens {
                if let postings = byToken[tok], postings.count <= 80 {
                    for idx in postings {
                        candidateCounts[idx, default: 0] += 1
                    }
                }
            }

            let streamTokenSet = Set(streamFP.tokens)
            var bestFuzzyID: String?
            var bestFuzzyScore = Int.min
            for (candIdx, _) in candidateCounts {
                let cand = allCandidates[candIdx]
                guard streamFP.numbers == cand.fingerprint.numbers,
                      streamFP.timeshift == cand.fingerprint.timeshift,
                      ChannelFingerprint.regionsAreCompatible(streamFP.region, cand.fingerprint.region) else {
                    continue
                }
                let candSet = Set(cand.fingerprint.tokens)
                let inter = streamTokenSet.intersection(candSet).count
                let union = streamTokenSet.union(candSet).count
                guard union > 0 else { continue }
                let jaccard = Double(inter) / Double(union)
                guard jaccard >= 0.72 else { continue }
                let baseScore = scoreCompatibility(streamFP: streamFP, cand: cand, aliasTargetID: aliasTargetID)
                guard baseScore > Int.min else { continue }
                let total = baseScore + Int(jaccard * 40.0)
                if total > bestFuzzyScore {
                    bestFuzzyScore = total
                    bestFuzzyID = cand.epgID
                }
            }
            if let bestFuzzyID, bestFuzzyScore >= 105 {
                linked[stream.id] = bestFuzzyID
            }
        }

        return linked
    }
}

nonisolated enum EPGChannelMatcher {
    /// Builds the standard Xtream Codes `xmltv.php` feed URL when no custom XMLTV URL is configured.
    static func xtreamXMLTVURL(for credentials: ProviderCredentials) -> URL? {
        let clean = credentials.normalized
        guard !clean.isM3U,
              !clean.username.isEmpty,
              !clean.password.isEmpty,
              let base = URL(string: clean.server),
              var comps = URLComponents(url: base.appendingPathComponent("xmltv.php"), resolvingAgainstBaseURL: false) else {
            return nil
        }
        comps.queryItems = [
            URLQueryItem(name: "username", value: clean.username),
            URLQueryItem(name: "password", value: clean.password)
        ]
        return comps.url
    }

    /// Resolves XMLTV EPG listings for a stream using pre-linked SmartEPGLinker map first, then fallback normalized keys.
    static func matchPrograms(
        for item: StreamItem,
        in xmltvMap: [String: [EPGProgram]],
        linkedChannelID: String? = nil
    ) -> [EPGProgram]? {
        guard !xmltvMap.isEmpty else { return nil }
        if let linked = linkedChannelID, let hit = xmltvMap[linked], !hit.isEmpty {
            return hit
        }
        if let rawID = item.epgChannelID?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !rawID.isEmpty {
            if let hit = xmltvMap[rawID], !hit.isEmpty { return hit }
            let baseID = rawID.split(separator: ".").first.map(String.init) ?? rawID
            if !baseID.isEmpty, let hit = xmltvMap[baseID], !hit.isEmpty { return hit }
            let normID = ChannelLogoCatalog.normalize(rawID)
            if !normID.isEmpty, let hit = xmltvMap[normID], !hit.isEmpty { return hit }
        }
        let lowerName = item.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let hit = xmltvMap[lowerName], !hit.isEmpty { return hit }

        let canonical = TitleDeduplicator.canonicalKey(for: item.name)
        if !canonical.isEmpty {
            if let hit = xmltvMap[canonical], !hit.isEmpty { return hit }
            let normCanon = ChannelLogoCatalog.normalize(canonical)
            if !normCanon.isEmpty, let hit = xmltvMap[normCanon], !hit.isEmpty { return hit }
        }

        let normalized = ChannelLogoCatalog.normalize(item.name)
        if !normalized.isEmpty, let hit = xmltvMap[normalized], !hit.isEmpty {
            return hit
        }
        return nil
    }
}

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

    static func clearAll(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key)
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

// MARK: - Last-Channel Recall & Recent Live History

nonisolated struct LastChannelRecall: Codable, Equatable, Sendable {
    static let maxRecent = 30

    var currentChannelID: String?
    var previousChannelID: String?
    var recentChannelIDs: [String] = []
    var channelTunedAt: [String: Date] = [:]
    var removedChannelDates: [String: Date] = [:]

    init(
        currentChannelID: String? = nil,
        previousChannelID: String? = nil,
        recentChannelIDs: [String] = [],
        channelTunedAt: [String: Date] = [:],
        removedChannelDates: [String: Date] = [:]
    ) {
        self.currentChannelID = currentChannelID
        self.previousChannelID = previousChannelID
        self.recentChannelIDs = recentChannelIDs
        self.channelTunedAt = channelTunedAt
        self.removedChannelDates = removedChannelDates
    }

    enum CodingKeys: String, CodingKey {
        case currentChannelID, previousChannelID, recentChannelIDs, channelTunedAt, removedChannelDates
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        currentChannelID = try? c.decodeIfPresent(String.self, forKey: .currentChannelID)
        previousChannelID = try? c.decodeIfPresent(String.self, forKey: .previousChannelID)
        if let decoded = try? c.decodeIfPresent([String].self, forKey: .recentChannelIDs), !decoded.isEmpty {
            recentChannelIDs = decoded
        } else {
            var migrated: [String] = []
            for cid in [currentChannelID, previousChannelID].compactMap({ $0 }) where !cid.isEmpty && !migrated.contains(cid) {
                migrated.append(cid)
            }
            recentChannelIDs = migrated
        }
        channelTunedAt = (try? c.decodeIfPresent([String: Date].self, forKey: .channelTunedAt)) ?? [:]
        removedChannelDates = (try? c.decodeIfPresent([String: Date].self, forKey: .removedChannelDates)) ?? [:]
    }

    mutating func recordTune(to channelID: String, at now: Date = .now) {
        let clean = channelID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if currentChannelID != clean {
            previousChannelID = currentChannelID
            currentChannelID = clean
        }
        recentChannelIDs.removeAll { $0 == clean }
        recentChannelIDs.insert(clean, at: 0)
        if recentChannelIDs.count > Self.maxRecent {
            recentChannelIDs.removeLast(recentChannelIDs.count - Self.maxRecent)
        }
        channelTunedAt[clean] = now
        removedChannelDates.removeValue(forKey: clean)
        let activeSet = Set(recentChannelIDs)
        channelTunedAt = channelTunedAt.filter { activeSet.contains($0.key) }
    }

    mutating func removeRecent(_ channelID: String, at now: Date = .now) {
        recentChannelIDs.removeAll { $0 == channelID }
        channelTunedAt.removeValue(forKey: channelID)
        removedChannelDates[channelID] = now
        if removedChannelDates.count > 60 {
            let trimmed = removedChannelDates.sorted { $0.value > $1.value }.prefix(60)
            removedChannelDates = Dictionary(uniqueKeysWithValues: trimmed.map { ($0.key, $0.value) })
        }
        if currentChannelID == channelID {
            currentChannelID = recentChannelIDs.first
        }
        if previousChannelID == channelID {
            previousChannelID = recentChannelIDs.dropFirst().first
        }
    }

    /// Deterministic cross-device merge of recently played Live TV channels:
    /// unions channels from both devices ordered by recency while respecting `historyClearedAt` and per-channel removals.
    static func merge(
        local: LastChannelRecall,
        localUpdatedAt: Date,
        remote: LastChannelRecall,
        remoteUpdatedAt: Date,
        clearedAt: Date? = nil
    ) -> (value: LastChannelRecall, updatedAt: Date) {
        let latestUpdated = max(localUpdatedAt, remoteUpdatedAt)
        var mergedRemoved = local.removedChannelDates
        for (id, date) in remote.removedChannelDates {
            if let existing = mergedRemoved[id] {
                if date > existing { mergedRemoved[id] = date }
            } else {
                mergedRemoved[id] = date
            }
        }
        if let clearedAt {
            mergedRemoved = mergedRemoved.filter { $0.value > clearedAt }
        }
        if mergedRemoved.count > 60 {
            let trimmed = mergedRemoved.sorted { $0.value > $1.value }.prefix(60)
            mergedRemoved = Dictionary(uniqueKeysWithValues: trimmed.map { ($0.key, $0.value) })
        }

        var tunedDates: [String: Date] = [:]
        func ingest(_ recall: LastChannelRecall, fallbackBase: Date) {
            if let clearedAt, fallbackBase <= clearedAt, recall.channelTunedAt.isEmpty {
                return
            }
            for (idx, cid) in recall.recentChannelIDs.enumerated() where !cid.isEmpty {
                // Synthetic sub-second offset preserves original order for legacy entries without per-channel timestamps
                let date = recall.channelTunedAt[cid] ?? fallbackBase.addingTimeInterval(-Double(idx) * 0.001)
                if let clearedAt, date <= clearedAt { continue }
                if let removed = mergedRemoved[cid], date <= removed { continue }
                if let existing = tunedDates[cid] {
                    if date > existing { tunedDates[cid] = date }
                } else {
                    tunedDates[cid] = date
                }
            }
        }

        ingest(local, fallbackBase: localUpdatedAt)
        ingest(remote, fallbackBase: remoteUpdatedAt)

        let orderedIDs = tunedDates
            .sorted { lhs, rhs in
                if lhs.value != rhs.value { return lhs.value > rhs.value }
                return lhs.key < rhs.key
            }
            .prefix(Self.maxRecent)
            .map(\.key)
        let activeSet = Set(orderedIDs)
        let prunedTuned = tunedDates.filter { activeSet.contains($0.key) }

        let result = LastChannelRecall(
            currentChannelID: orderedIDs.first,
            previousChannelID: orderedIDs.dropFirst().first,
            recentChannelIDs: orderedIDs,
            channelTunedAt: prunedTuned,
            removedChannelDates: mergedRemoved
        )
        return (result, latestUpdated)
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
    private static let profilesUpdatedAtKey = "ozotv.userProfiles.updatedAt.v1"
    private static let deletedProfilesKey = "ozotv.userProfiles.deleted.v1"
    private static let activeIDKey = "ozotv.activeUserProfileID.v1"

    static func loadProfiles(defaults: UserDefaults = .standard) -> [UserProfile] {
        guard let data = defaults.data(forKey: profilesKey),
              let decoded = try? JSONDecoder().decode([UserProfile].self, from: data),
              !decoded.isEmpty else {
            return [.mainDefault]
        }
        return decoded
    }

    static func profilesUpdatedAt(defaults: UserDefaults = .standard) -> Date {
        (defaults.object(forKey: profilesUpdatedAtKey) as? Date) ?? .distantPast
    }

    static func loadDeletedProfileIDs(defaults: UserDefaults = .standard) -> [String: Date] {
        guard let data = defaults.data(forKey: deletedProfilesKey),
              let decoded = try? JSONDecoder().decode([String: Date].self, from: data) else {
            return [:]
        }
        return decoded
    }

    static func saveDeletedProfileIDs(_ map: [String: Date], defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(map) else { return }
        defaults.set(data, forKey: deletedProfilesKey)
    }

    static func recordProfileDeletion(id: String, at date: Date = .now, defaults: UserDefaults = .standard) {
        guard id != UserProfile.defaultID else { return }
        var map = loadDeletedProfileIDs(defaults: defaults)
        map[id] = date
        saveDeletedProfileIDs(map, defaults: defaults)
    }

    static func saveProfiles(
        _ profiles: [UserProfile],
        updatedAt: Date = .now,
        defaults: UserDefaults = .standard
    ) {
        let nonEmpty = profiles.isEmpty ? [.mainDefault] : Array(profiles.prefix(6))
        guard let data = try? JSONEncoder().encode(nonEmpty) else { return }
        defaults.set(data, forKey: profilesKey)
        defaults.set(updatedAt, forKey: profilesUpdatedAtKey)
    }

    static func activeProfileID(defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: activeIDKey) ?? UserProfile.defaultID
    }

    static func setActiveProfileID(_ id: String, defaults: UserDefaults = .standard) {
        defaults.set(id, forKey: activeIDKey)
    }
}

// MARK: - Transport-Agnostic Multi-Device Profile & Config Sync (Layer 1 LAN / Layer 2 iCloud / Layer 3 Future)

nonisolated enum OzSyncAccountKey {
    /// Deterministic SHA-256 account key from normalized provider server + username so unrelated accounts never merge.
    static func make(from credentials: ProviderCredentials) -> String {
        guard let raw = identity(of: credentials) else { return "" }
        let digest = SHA256.hash(data: Data(raw.utf8))
        return digest.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    fileprivate static func identity(of credentials: ProviderCredentials) -> String? {
        let clean = credentials.normalized
        guard clean.isComplete else { return nil }
        return "\(clean.sourceType.rawValue)|\(clean.server.lowercased())|\(clean.username.lowercased())"
    }
}

/// Encrypts sync data with a key made from the provider sign-in, so only devices with the same account can read or send it.
/// `OzSyncAccountKey` can't protect it, because that is no secret. The Android app's `SyncSeal` must match.
nonisolated enum OzSyncSeal {
    static func seal(_ bundle: OzSyncBundle, for credentials: ProviderCredentials) -> Data? {
        guard let key = key(for: credentials),
              let raw = try? JSONEncoder().encode(bundle),
              let framed = OzSyncFrameCodec.encode(raw) else { return nil }
        return try? AES.GCM.seal(framed, using: key).combined
    }

    static func open(_ sealed: Data, for credentials: ProviderCredentials) -> OzSyncBundle? {
        guard let key = key(for: credentials),
              let box = try? AES.GCM.SealedBox(combined: sealed),
              let framed = try? AES.GCM.open(box, using: key),
              let raw = OzSyncFrameCodec.decodePayload(fromFrame: framed) else { return nil }
        return try? JSONDecoder().decode(OzSyncBundle.self, from: raw)
    }

    private static func key(for credentials: ProviderCredentials) -> SymmetricKey? {
        guard let identity = OzSyncAccountKey.identity(of: credentials) else { return nil }
        // A playlist has no password; its link is already part of the identity.
        let password = credentials.sourceType == .xtream ? credentials.password.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: Data("\(identity)|\(password)".utf8)),
            info: Data("OzOTV sync v1".utf8),
            outputByteCount: 32
        )
    }
}

nonisolated enum OzSyncDeviceIdentity {
    private static let key = "ozotv.syncDeviceID.v1"

    static func deviceID(defaults: UserDefaults = .standard) -> String {
        if let existing = defaults.string(forKey: key), !existing.isEmpty {
            return existing
        }
        let fresh = UUID().uuidString.lowercased()
        defaults.set(fresh, forKey: key)
        return fresh
    }
}

/// Synced subset of `AppSettings`; device-local hardware/playback/network fields stay per-device.
nonisolated struct SyncedSharedSettings: Codable, Equatable, Sendable {
    var updatedAt: Date = .distantPast
    var appLanguage: String = "system"
    var accentTheme: String = "cyan"
    var startScreen: String = "home"
    var defaultSortAlphabetically: Bool = false
    var showContinueWatchingOnHome: Bool = true
    var preferredAudioLanguage: String = "system"
    var preferredSubtitleLanguage: String = "off"
    var subtitleSize: String = "medium"
    var subtitleColor: String = "white"
    var subtitleBackgroundOpacity: Int = 128
    var rememberTrackLanguages: Bool = true
    var autoPlayNextEpisode: Bool = true
    var showMovieDetailsScreen: Bool = true
    var parentalPIN: String = ""
    var maxMovieRating: String = "all"
    var libraryRefreshHours: Int = 24
    var showProfilePickerOnLaunch: Bool = true
    var deviceSyncIntervalMinutes: Int = 15
    var showSmartRecommendations: Bool = false
    var topShelfStyle: String = "poster"
    var topShelfContent: String = "featured"

    init(
        updatedAt: Date = .distantPast,
        appLanguage: String = "system",
        accentTheme: String = "cyan",
        startScreen: String = "home",
        defaultSortAlphabetically: Bool = false,
        showContinueWatchingOnHome: Bool = true,
        preferredAudioLanguage: String = "system",
        preferredSubtitleLanguage: String = "off",
        subtitleSize: String = "medium",
        subtitleColor: String = "white",
        subtitleBackgroundOpacity: Int = 128,
        rememberTrackLanguages: Bool = true,
        autoPlayNextEpisode: Bool = true,
        showMovieDetailsScreen: Bool = true,
        parentalPIN: String = "",
        maxMovieRating: String = "all",
        libraryRefreshHours: Int = 24,
        showProfilePickerOnLaunch: Bool = true,
        deviceSyncIntervalMinutes: Int = 15,
        showSmartRecommendations: Bool = false,
        topShelfStyle: String = "poster",
        topShelfContent: String = "featured"
    ) {
        self.updatedAt = updatedAt
        self.appLanguage = appLanguage
        self.accentTheme = accentTheme
        self.startScreen = startScreen
        self.defaultSortAlphabetically = defaultSortAlphabetically
        self.showContinueWatchingOnHome = showContinueWatchingOnHome
        self.preferredAudioLanguage = preferredAudioLanguage
        self.preferredSubtitleLanguage = preferredSubtitleLanguage
        self.subtitleSize = subtitleSize
        self.subtitleColor = subtitleColor
        self.subtitleBackgroundOpacity = subtitleBackgroundOpacity
        self.rememberTrackLanguages = rememberTrackLanguages
        self.autoPlayNextEpisode = autoPlayNextEpisode
        self.showMovieDetailsScreen = showMovieDetailsScreen
        self.parentalPIN = parentalPIN
        self.maxMovieRating = maxMovieRating
        self.libraryRefreshHours = libraryRefreshHours
        self.showProfilePickerOnLaunch = showProfilePickerOnLaunch
        self.deviceSyncIntervalMinutes = deviceSyncIntervalMinutes
        self.showSmartRecommendations = showSmartRecommendations
        self.topShelfStyle = topShelfStyle
        self.topShelfContent = topShelfContent
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        updatedAt = (try? c.decode(Date.self, forKey: .updatedAt)) ?? .distantPast
        appLanguage = (try? c.decode(String.self, forKey: .appLanguage)) ?? "system"
        accentTheme = (try? c.decode(String.self, forKey: .accentTheme)) ?? "cyan"
        startScreen = (try? c.decode(String.self, forKey: .startScreen)) ?? "home"
        defaultSortAlphabetically = (try? c.decode(Bool.self, forKey: .defaultSortAlphabetically)) ?? false
        showContinueWatchingOnHome = (try? c.decode(Bool.self, forKey: .showContinueWatchingOnHome)) ?? true
        preferredAudioLanguage = (try? c.decode(String.self, forKey: .preferredAudioLanguage)) ?? "system"
        preferredSubtitleLanguage = (try? c.decode(String.self, forKey: .preferredSubtitleLanguage)) ?? "off"
        subtitleSize = (try? c.decode(String.self, forKey: .subtitleSize)) ?? "medium"
        subtitleColor = (try? c.decode(String.self, forKey: .subtitleColor)) ?? "white"
        subtitleBackgroundOpacity = (try? c.decode(Int.self, forKey: .subtitleBackgroundOpacity)) ?? 128
        rememberTrackLanguages = (try? c.decode(Bool.self, forKey: .rememberTrackLanguages)) ?? true
        autoPlayNextEpisode = (try? c.decode(Bool.self, forKey: .autoPlayNextEpisode)) ?? true
        showMovieDetailsScreen = (try? c.decode(Bool.self, forKey: .showMovieDetailsScreen)) ?? true
        parentalPIN = (try? c.decode(String.self, forKey: .parentalPIN)) ?? ""
        maxMovieRating = (try? c.decode(String.self, forKey: .maxMovieRating)) ?? "all"
        libraryRefreshHours = (try? c.decode(Int.self, forKey: .libraryRefreshHours)) ?? 24
        showProfilePickerOnLaunch = (try? c.decode(Bool.self, forKey: .showProfilePickerOnLaunch)) ?? true
        deviceSyncIntervalMinutes = (try? c.decode(Int.self, forKey: .deviceSyncIntervalMinutes)) ?? 15
        showSmartRecommendations = (try? c.decode(Bool.self, forKey: .showSmartRecommendations)) ?? false
        topShelfStyle = (try? c.decode(String.self, forKey: .topShelfStyle)) ?? "poster"
        topShelfContent = (try? c.decode(String.self, forKey: .topShelfContent)) ?? "featured"
    }

    static func from(_ s: AppSettings, updatedAt: Date) -> SyncedSharedSettings {
        SyncedSharedSettings(
            updatedAt: updatedAt,
            appLanguage: s.appLanguage,
            accentTheme: s.accentTheme,
            startScreen: s.startScreen,
            defaultSortAlphabetically: s.defaultSortAlphabetically,
            showContinueWatchingOnHome: s.showContinueWatchingOnHome,
            preferredAudioLanguage: s.preferredAudioLanguage,
            preferredSubtitleLanguage: s.preferredSubtitleLanguage,
            subtitleSize: s.subtitleSize,
            subtitleColor: s.subtitleColor,
            subtitleBackgroundOpacity: s.subtitleBackgroundOpacity,
            rememberTrackLanguages: s.rememberTrackLanguages,
            autoPlayNextEpisode: s.autoPlayNextEpisode,
            showMovieDetailsScreen: s.showMovieDetailsScreen,
            parentalPIN: s.parentalPIN,
            maxMovieRating: s.maxMovieRating,
            libraryRefreshHours: s.libraryRefreshHours,
            showProfilePickerOnLaunch: s.showProfilePickerOnLaunch,
            deviceSyncIntervalMinutes: s.deviceSyncIntervalMinutes,
            showSmartRecommendations: s.showSmartRecommendations,
            topShelfStyle: s.topShelfStyle,
            topShelfContent: s.topShelfContent
        )
    }

    /// Applies shared settings onto a device's local `AppSettings`, preserving all device-local playback/hardware settings.
    func applying(to local: AppSettings) -> AppSettings {
        var copy = local
        copy.appLanguage = appLanguage
        copy.accentTheme = accentTheme
        copy.startScreen = startScreen
        copy.defaultSortAlphabetically = defaultSortAlphabetically
        copy.showContinueWatchingOnHome = showContinueWatchingOnHome
        copy.preferredAudioLanguage = preferredAudioLanguage
        copy.preferredSubtitleLanguage = preferredSubtitleLanguage
        copy.subtitleSize = subtitleSize
        copy.subtitleColor = subtitleColor
        copy.subtitleBackgroundOpacity = subtitleBackgroundOpacity
        copy.rememberTrackLanguages = rememberTrackLanguages
        copy.autoPlayNextEpisode = autoPlayNextEpisode
        copy.showMovieDetailsScreen = showMovieDetailsScreen
        copy.parentalPIN = parentalPIN
        copy.maxMovieRating = maxMovieRating
        copy.libraryRefreshHours = libraryRefreshHours
        copy.showProfilePickerOnLaunch = showProfilePickerOnLaunch
        copy.deviceSyncIntervalMinutes = deviceSyncIntervalMinutes
        copy.showSmartRecommendations = showSmartRecommendations
        copy.topShelfStyle = topShelfStyle
        copy.topShelfContent = topShelfContent
        return copy
    }
}

nonisolated struct SyncedEPGConfig: Codable, Equatable, Sendable {
    var updatedAt: Date = .distantPast
    var manualOverrides: [String: String] = [:]
    var channelOffsets: [String: Int] = [:]
    var selectedPackIDs: [String] = []
}

nonisolated struct ProfileSyncSnapshot: Codable, Equatable, Sendable {
    var taste: TasteProfile = .default
    var watchHistory: [WatchHistoryEntry] = []
    var historyClearedAt: Date? = nil
    var deletedHistoryIDs: [String: Date] = [:]
    var favourites: SyncedCollectionEnvelope<[FavouriteEntry]> = SyncedCollectionEnvelope(updatedAt: .distantPast, value: [])
    var watchLater: SyncedCollectionEnvelope<[WatchLaterEntry]> = SyncedCollectionEnvelope(updatedAt: .distantPast, value: [])
    var hiddenCategoryKeys: SyncedCollectionEnvelope<[String]> = SyncedCollectionEnvelope(updatedAt: .distantPast, value: [])
    var pinnedCategoryKeys: SyncedCollectionEnvelope<[String]> = SyncedCollectionEnvelope(updatedAt: .distantPast, value: [])
    var customChannelLists: SyncedCollectionEnvelope<[CustomChannelList]> = SyncedCollectionEnvelope(updatedAt: .distantPast, value: [])
    var recentLive: SyncedCollectionEnvelope<LastChannelRecall> = SyncedCollectionEnvelope(updatedAt: .distantPast, value: LastChannelRecall())
    var newEpisodeAlerts: SyncedCollectionEnvelope<[NewEpisodeAlert]> = SyncedCollectionEnvelope(updatedAt: .distantPast, value: [])

    init(
        taste: TasteProfile = .default,
        watchHistory: [WatchHistoryEntry] = [],
        historyClearedAt: Date? = nil,
        deletedHistoryIDs: [String: Date] = [:],
        favourites: SyncedCollectionEnvelope<[FavouriteEntry]> = SyncedCollectionEnvelope(updatedAt: .distantPast, value: []),
        watchLater: SyncedCollectionEnvelope<[WatchLaterEntry]> = SyncedCollectionEnvelope(updatedAt: .distantPast, value: []),
        hiddenCategoryKeys: SyncedCollectionEnvelope<[String]> = SyncedCollectionEnvelope(updatedAt: .distantPast, value: []),
        pinnedCategoryKeys: SyncedCollectionEnvelope<[String]> = SyncedCollectionEnvelope(updatedAt: .distantPast, value: []),
        customChannelLists: SyncedCollectionEnvelope<[CustomChannelList]> = SyncedCollectionEnvelope(updatedAt: .distantPast, value: []),
        recentLive: SyncedCollectionEnvelope<LastChannelRecall> = SyncedCollectionEnvelope(updatedAt: .distantPast, value: LastChannelRecall()),
        newEpisodeAlerts: SyncedCollectionEnvelope<[NewEpisodeAlert]> = SyncedCollectionEnvelope(updatedAt: .distantPast, value: [])
    ) {
        self.taste = taste
        self.watchHistory = watchHistory
        self.historyClearedAt = historyClearedAt
        self.deletedHistoryIDs = deletedHistoryIDs
        self.favourites = favourites
        self.watchLater = watchLater
        self.hiddenCategoryKeys = hiddenCategoryKeys
        self.pinnedCategoryKeys = pinnedCategoryKeys
        self.customChannelLists = customChannelLists
        self.recentLive = recentLive
        self.newEpisodeAlerts = newEpisodeAlerts
    }

    enum CodingKeys: String, CodingKey {
        case taste, watchHistory, historyClearedAt, deletedHistoryIDs, favourites, watchLater
        case hiddenCategoryKeys, pinnedCategoryKeys, customChannelLists, recentLive, newEpisodeAlerts
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        taste = (try? c.decode(TasteProfile.self, forKey: .taste)) ?? .default
        watchHistory = (try? c.decode([WatchHistoryEntry].self, forKey: .watchHistory)) ?? []
        historyClearedAt = try? c.decodeIfPresent(Date.self, forKey: .historyClearedAt)
        deletedHistoryIDs = (try? c.decodeIfPresent([String: Date].self, forKey: .deletedHistoryIDs)) ?? [:]
        favourites = (try? c.decode(SyncedCollectionEnvelope<[FavouriteEntry]>.self, forKey: .favourites)) ?? SyncedCollectionEnvelope(updatedAt: .distantPast, value: [])
        watchLater = (try? c.decode(SyncedCollectionEnvelope<[WatchLaterEntry]>.self, forKey: .watchLater)) ?? SyncedCollectionEnvelope(updatedAt: .distantPast, value: [])
        hiddenCategoryKeys = (try? c.decode(SyncedCollectionEnvelope<[String]>.self, forKey: .hiddenCategoryKeys)) ?? SyncedCollectionEnvelope(updatedAt: .distantPast, value: [])
        pinnedCategoryKeys = (try? c.decode(SyncedCollectionEnvelope<[String]>.self, forKey: .pinnedCategoryKeys)) ?? SyncedCollectionEnvelope(updatedAt: .distantPast, value: [])
        customChannelLists = (try? c.decode(SyncedCollectionEnvelope<[CustomChannelList]>.self, forKey: .customChannelLists)) ?? SyncedCollectionEnvelope(updatedAt: .distantPast, value: [])
        recentLive = (try? c.decodeIfPresent(SyncedCollectionEnvelope<LastChannelRecall>.self, forKey: .recentLive)) ?? SyncedCollectionEnvelope(updatedAt: .distantPast, value: LastChannelRecall())
        newEpisodeAlerts = (try? c.decodeIfPresent(SyncedCollectionEnvelope<[NewEpisodeAlert]>.self, forKey: .newEpisodeAlerts)) ?? SyncedCollectionEnvelope(updatedAt: .distantPast, value: [])
    }
}

nonisolated struct OzSyncBundle: Codable, Equatable, Sendable {
    var schemaVersion: Int = 1
    var accountKey: String
    var deviceID: String
    var deviceName: String
    var generatedAt: Date
    var profiles: [UserProfile]
    var profilesUpdatedAt: Date
    var deletedProfileIDs: [String: Date]
    var profileData: [String: ProfileSyncSnapshot]
    var sharedSettings: SyncedSharedSettings
    var epgConfig: SyncedEPGConfig
}

/// Authenticated payload sent ONLY during explicit initial Apple TV setup from iPhone.
nonisolated struct OzDeviceSetupPayload: Codable, Equatable, Sendable {
    var pairingCode: String
    var credentials: ProviderCredentials
    var bundle: OzSyncBundle
}

/// Length-prefixed zlib framing (`"OZSF"` + UInt32 big-endian compressed byte count + zlib payload)
/// so multi-profile sync bundles travel reliably over TCP without single-read truncation.
nonisolated enum OzSyncFrameCodec {
    static let magicBytes: [UInt8] = [0x4F, 0x5A, 0x53, 0x46] // "OZSF"
    static let headerLength = 8
    static let maxFrameBytes = 4 * 1024 * 1024
    static let maxDecompressedBytes = 16 * 1024 * 1024

    static func encode(_ rawPayload: Data) -> Data? {
        guard rawPayload.count <= maxDecompressedBytes,
              let compressed = try? (rawPayload as NSData).compressed(using: .zlib) as Data,
              compressed.count <= maxFrameBytes else {
            return nil
        }
        var out = Data(capacity: headerLength + compressed.count)
        out.append(contentsOf: magicBytes)
        var lengthBE = UInt32(compressed.count).bigEndian
        withUnsafeBytes(of: &lengthBE) { out.append(contentsOf: $0) }
        out.append(compressed)
        return out
    }

    static func hasMagicHeader(_ data: Data) -> Bool {
        data.count >= 4 && Array(data.prefix(4)) == magicBytes
    }

    static func expectedTotalLength(fromHeader data: Data) -> Int? {
        guard data.count >= headerLength, hasMagicHeader(data) else { return nil }
        let lenBytes = data[data.startIndex.advanced(by: 4)..<data.startIndex.advanced(by: 8)]
        let payloadLen = lenBytes.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        guard payloadLen > 0 && Int(payloadLen) <= maxFrameBytes else { return nil }
        return headerLength + Int(payloadLen)
    }

    static func decodePayload(fromFrame frame: Data) -> Data? {
        guard let totalLen = expectedTotalLength(fromHeader: frame),
              frame.count >= totalLen else {
            return nil
        }
        let start = frame.startIndex.advanced(by: headerLength)
        let end = frame.startIndex.advanced(by: totalLen)
        let compressed = Data(frame[start..<end])
        return decompressBoundedZlib(compressed, maxOutputBytes: maxDecompressedBytes)
    }

    /// Streams `COMPRESSION_ZLIB` decompression with a hard output cap so a malicious 4 MB zlib bomb cannot OOM the device.
    private static func decompressBoundedZlib(_ compressed: Data, maxOutputBytes: Int) -> Data? {
        guard !compressed.isEmpty else { return nil }
        let dummyDst = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        let dummySrc = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer {
            dummyDst.deallocate()
            dummySrc.deallocate()
        }
        var stream = compression_stream(
            dst_ptr: dummyDst,
            dst_size: 0,
            src_ptr: UnsafePointer(dummySrc),
            src_size: 0,
            state: nil
        )
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) != COMPRESSION_STATUS_ERROR else {
            return nil
        }
        defer { compression_stream_destroy(&stream) }

        let chunkSize = 64 * 1024
        var chunk = [UInt8](repeating: 0, count: chunkSize)
        var output = Data()

        return compressed.withUnsafeBytes { rawSrc -> Data? in
            guard let base = rawSrc.bindMemory(to: UInt8.self).baseAddress else { return nil }
            stream.src_ptr = base
            stream.src_size = compressed.count

            while true {
                let status: compression_status = chunk.withUnsafeMutableBufferPointer { dstBuf in
                    stream.dst_ptr = dstBuf.baseAddress!
                    stream.dst_size = chunkSize
                    return compression_stream_process(&stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                }
                let produced = chunkSize - stream.dst_size
                if produced > 0 {
                    if output.count + produced > maxOutputBytes {
                        return nil
                    }
                    output.append(chunk, count: produced)
                }
                switch status {
                case COMPRESSION_STATUS_OK:
                    continue
                case COMPRESSION_STATUS_END:
                    return output
                default:
                    return nil
                }
            }
        }
    }
}

/// Pure, deterministic conflict-free merge engine for `OzSyncBundle`.
nonisolated enum OzSyncMerger {
    struct MergeOutcome: Sendable {
        let merged: OzSyncBundle
        let didChangeLocal: Bool
    }

    static func merge(
        local: OzSyncBundle,
        remote: OzSyncBundle,
        allowCrossAccountOverride: Bool = false
    ) -> MergeOutcome {
        if !allowCrossAccountOverride {
            guard !local.accountKey.isEmpty, local.accountKey == remote.accountKey else {
                return MergeOutcome(merged: local, didChangeLocal: false)
            }
        }

        // 1. Merge deletion tombstones (latest tombstone per profile ID wins)
        var mergedDeleted = local.deletedProfileIDs
        for (id, date) in remote.deletedProfileIDs where id != UserProfile.defaultID {
            if let existing = mergedDeleted[id] {
                if date > existing { mergedDeleted[id] = date }
            } else {
                mergedDeleted[id] = date
            }
        }

        // 2. Merge Profiles list
        let latestProfilesDate = max(local.profilesUpdatedAt, remote.profilesUpdatedAt)
        let preferRemoteProfileEdits = remote.profilesUpdatedAt > local.profilesUpdatedAt
        var profileByID: [String: UserProfile] = [:]
        var orderedIDs: [String] = []
        for p in local.profiles {
            profileByID[p.id] = p
            orderedIDs.append(p.id)
        }
        for p in remote.profiles {
            if profileByID[p.id] == nil {
                profileByID[p.id] = p
                orderedIDs.append(p.id)
            } else if preferRemoteProfileEdits {
                profileByID[p.id] = p
            }
        }
        var mergedProfiles: [UserProfile] = orderedIDs.compactMap { id -> UserProfile? in
            if id != UserProfile.defaultID,
               let deletedAt = mergedDeleted[id],
               deletedAt >= latestProfilesDate {
                return nil
            }
            return profileByID[id]
        }
        if !mergedProfiles.contains(where: { $0.id == UserProfile.defaultID }) {
            mergedProfiles.insert(.mainDefault, at: 0)
        }
        mergedProfiles = Array(mergedProfiles.prefix(6))

        // 3. Merge per-profile snapshots
        var mergedProfileData: [String: ProfileSyncSnapshot] = [:]
        for profile in mergedProfiles {
            let lSnap = local.profileData[profile.id]
            let rSnap = remote.profileData[profile.id]
            switch (lSnap, rSnap) {
            case let (l?, r?):
                mergedProfileData[profile.id] = mergeProfileSnapshot(local: l, remote: r)
            case let (l?, nil):
                mergedProfileData[profile.id] = l
            case let (nil, r?):
                mergedProfileData[profile.id] = r
            case (nil, nil):
                mergedProfileData[profile.id] = ProfileSyncSnapshot()
            }
        }

        // 4. Merge Shared Settings (newer updatedAt wins)
        let mergedSettings: SyncedSharedSettings = remote.sharedSettings.updatedAt > local.sharedSettings.updatedAt
            ? remote.sharedSettings
            : local.sharedSettings

        // 5. Merge EPG Config (newer updatedAt wins; if equal timestamps, union maps)
        let mergedEPG: SyncedEPGConfig = {
            if remote.epgConfig.updatedAt > local.epgConfig.updatedAt {
                return remote.epgConfig
            }
            if local.epgConfig.updatedAt > remote.epgConfig.updatedAt {
                return local.epgConfig
            }
            var combinedOverrides = local.epgConfig.manualOverrides
            for (k, v) in remote.epgConfig.manualOverrides where combinedOverrides[k] == nil {
                combinedOverrides[k] = v
            }
            var combinedOffsets = local.epgConfig.channelOffsets
            for (k, v) in remote.epgConfig.channelOffsets where combinedOffsets[k] == nil {
                combinedOffsets[k] = v
            }
            let packs = local.epgConfig.selectedPackIDs.isEmpty ? remote.epgConfig.selectedPackIDs : local.epgConfig.selectedPackIDs
            return SyncedEPGConfig(
                updatedAt: max(local.epgConfig.updatedAt, remote.epgConfig.updatedAt),
                manualOverrides: combinedOverrides,
                channelOffsets: combinedOffsets,
                selectedPackIDs: packs
            )
        }()

        let resolvedAccountKey = local.accountKey.isEmpty ? remote.accountKey : local.accountKey
        let merged = OzSyncBundle(
            schemaVersion: 1,
            accountKey: resolvedAccountKey,
            deviceID: local.deviceID,
            deviceName: local.deviceName,
            generatedAt: max(local.generatedAt, remote.generatedAt),
            profiles: mergedProfiles,
            profilesUpdatedAt: latestProfilesDate,
            deletedProfileIDs: mergedDeleted,
            profileData: mergedProfileData,
            sharedSettings: mergedSettings,
            epgConfig: mergedEPG
        )

        let changed = merged.profiles != local.profiles
            || merged.deletedProfileIDs != local.deletedProfileIDs
            || merged.profileData != local.profileData
            || merged.sharedSettings != local.sharedSettings
            || merged.epgConfig != local.epgConfig
            || merged.accountKey != local.accountKey

        return MergeOutcome(merged: merged, didChangeLocal: changed)
    }

    static func mergeProfileSnapshot(
        local: ProfileSyncSnapshot,
        remote: ProfileSyncSnapshot
    ) -> ProfileSyncSnapshot {
        let mergedHistory = UserLibrarySyncMerger.mergeHistory(
            local: local.watchHistory,
            localClearedAt: local.historyClearedAt,
            localDeletedAt: local.deletedHistoryIDs,
            remote: SyncedHistoryPayload(
                updatedAt: remote.watchHistory.first?.watchedAt ?? remote.historyClearedAt ?? .distantPast,
                clearedAt: remote.historyClearedAt,
                entries: remote.watchHistory,
                deletedEntryDates: remote.deletedHistoryIDs
            )
        )
        let favs = UserLibrarySyncMerger.resolveLatest(
            local: local.favourites.value,
            localUpdatedAt: local.favourites.updatedAt,
            remote: remote.favourites
        )
        let wl = UserLibrarySyncMerger.resolveLatest(
            local: local.watchLater.value,
            localUpdatedAt: local.watchLater.updatedAt,
            remote: remote.watchLater
        )
        let hidden = UserLibrarySyncMerger.resolveLatest(
            local: local.hiddenCategoryKeys.value,
            localUpdatedAt: local.hiddenCategoryKeys.updatedAt,
            remote: remote.hiddenCategoryKeys
        )
        let pinned = UserLibrarySyncMerger.resolveLatest(
            local: local.pinnedCategoryKeys.value,
            localUpdatedAt: local.pinnedCategoryKeys.updatedAt,
            remote: remote.pinnedCategoryKeys
        )
        let lists = UserLibrarySyncMerger.resolveLatest(
            local: local.customChannelLists.value,
            localUpdatedAt: local.customChannelLists.updatedAt,
            remote: remote.customChannelLists
        )
        let liveRecall = LastChannelRecall.merge(
            local: local.recentLive.value,
            localUpdatedAt: local.recentLive.updatedAt,
            remote: remote.recentLive.value,
            remoteUpdatedAt: remote.recentLive.updatedAt,
            clearedAt: mergedHistory.clearedAt
        )
        let alerts = NewEpisodeRadarStore.mergeAlerts(
            local: local.newEpisodeAlerts.value,
            localUpdatedAt: local.newEpisodeAlerts.updatedAt,
            remote: remote.newEpisodeAlerts,
            history: mergedHistory.entries
        )
        var mergedTaste = mergeTasteProfile(local: local.taste, remote: remote.taste)
        // If a title is actively in Continue Watching after history merge, heal any stale `watchedItemIDs` entry from older devices.
        let activeContinueIDs = Set(
            WatchHistory.continueWatching(from: mergedHistory.entries)
                .filter { !$0.manuallyMarkedWatched }
                .map(\.id)
        )
        if !activeContinueIDs.isEmpty {
            mergedTaste.watchedItemIDs.removeAll { activeContinueIDs.contains($0) }
        }
        return ProfileSyncSnapshot(
            taste: mergedTaste,
            watchHistory: mergedHistory.entries,
            historyClearedAt: mergedHistory.clearedAt,
            deletedHistoryIDs: mergedHistory.deletedEntryDates,
            favourites: SyncedCollectionEnvelope(updatedAt: favs.updatedAt, value: favs.value),
            watchLater: SyncedCollectionEnvelope(updatedAt: wl.updatedAt, value: wl.value),
            hiddenCategoryKeys: SyncedCollectionEnvelope(updatedAt: hidden.updatedAt, value: hidden.value),
            pinnedCategoryKeys: SyncedCollectionEnvelope(updatedAt: pinned.updatedAt, value: pinned.value),
            customChannelLists: SyncedCollectionEnvelope(updatedAt: lists.updatedAt, value: lists.value),
            recentLive: SyncedCollectionEnvelope(updatedAt: liveRecall.updatedAt, value: liveRecall.value),
            newEpisodeAlerts: alerts
        )
    }

    /// Field-level TasteProfile merge: unions behavioral sets (watched, loved, disliked, dismissed, directors, actors)
    /// while picking explicit taste preferences from whichever side has the newer `preferencesUpdatedAt`.
    static func mergeTasteProfile(local: TasteProfile, remote: TasteProfile) -> TasteProfile {
        let preferRemotePrefs = remote.preferencesUpdatedAt > local.preferencesUpdatedAt
        var merged = preferRemotePrefs ? remote : local

        func unionOrdered(_ a: [String], _ b: [String], cap: Int) -> [String] {
            var seen: Set<String> = []
            var out: [String] = []
            for item in a + b where seen.insert(item).inserted {
                out.append(item)
            }
            return out.count > cap ? Array(out.suffix(cap)) : out
        }

        let preferRemoteSignals = remote.updatedAt > local.updatedAt
        let firstLoved = preferRemoteSignals ? remote.lovedItemIDs : local.lovedItemIDs
        let secondLoved = preferRemoteSignals ? local.lovedItemIDs : remote.lovedItemIDs
        let firstDisliked = preferRemoteSignals ? remote.dislikedItemIDs : local.dislikedItemIDs
        let secondDisliked = preferRemoteSignals ? local.dislikedItemIDs : remote.dislikedItemIDs

        var loved = unionOrdered(firstLoved, secondLoved, cap: 300)
        var disliked = unionOrdered(firstDisliked, secondDisliked, cap: 300)
        // Resolve loved vs disliked conflict in favor of the newer side
        if preferRemoteSignals {
            let remoteDislikedSet = Set(remote.dislikedItemIDs)
            let remoteLovedSet = Set(remote.lovedItemIDs)
            loved.removeAll { remoteDislikedSet.contains($0) }
            disliked.removeAll { remoteLovedSet.contains($0) }
        } else {
            let localDislikedSet = Set(local.dislikedItemIDs)
            let localLovedSet = Set(local.lovedItemIDs)
            loved.removeAll { localDislikedSet.contains($0) }
            disliked.removeAll { localLovedSet.contains($0) }
        }

        merged.lovedItemIDs = loved
        merged.dislikedItemIDs = disliked
        merged.watchedItemIDs = unionOrdered(local.watchedItemIDs, remote.watchedItemIDs, cap: 1000)
        merged.dismissedItemIDs = unionOrdered(local.dismissedItemIDs, remote.dismissedItemIDs, cap: 300)
        merged.seedItemIDs = unionOrdered(local.seedItemIDs, remote.seedItemIDs, cap: 200)
        merged.seedCategoryKeys = unionOrdered(local.seedCategoryKeys, remote.seedCategoryKeys, cap: 60)
        merged.likedDirectors = unionOrdered(local.likedDirectors, remote.likedDirectors, cap: 100)
        merged.likedActors = unionOrdered(local.likedActors, remote.likedActors, cap: 150)

        var mergedWatchedCats = local.watchedCategoryKeys
        for (k, v) in remote.watchedCategoryKeys {
            mergedWatchedCats[k] = max(mergedWatchedCats[k] ?? 0, v)
        }
        merged.watchedCategoryKeys = mergedWatchedCats

        var mergedDownvotedCats = local.downvotedCategoryKeys
        for (k, v) in remote.downvotedCategoryKeys {
            mergedDownvotedCats[k] = max(mergedDownvotedCats[k] ?? 0, v)
        }
        merged.downvotedCategoryKeys = mergedDownvotedCats

        merged.updatedAt = max(local.updatedAt, remote.updatedAt)
        merged.preferencesUpdatedAt = max(local.preferencesUpdatedAt, remote.preferencesUpdatedAt)
        return merged
    }
}

/// Layer 2 Sync Transport: stores & loads the compressed canonical `OzSyncBundle` in iCloud Key-Value Store
/// (gracefully no-ops locally when iCloud KVS is unavailable or disabled).
nonisolated enum OzCloudSyncAdapter {
    private static let bundleKey = "ozotv.icloud.syncBundle.v1"
    private static let maxKVSBytes = 512 * 1024

    static func load(cloud: NSUbiquitousKeyValueStore = .default) -> OzSyncBundle? {
        cloud.synchronize()
        guard let framed = cloud.data(forKey: bundleKey),
              let raw = OzSyncFrameCodec.decodePayload(fromFrame: framed) else {
            return nil
        }
        return try? JSONDecoder().decode(OzSyncBundle.self, from: raw)
    }

    @discardableResult
    static func save(_ bundle: OzSyncBundle, cloud: NSUbiquitousKeyValueStore = .default) -> Bool {
        guard let raw = try? JSONEncoder().encode(bundle),
              let framed = OzSyncFrameCodec.encode(raw),
              framed.count <= maxKVSBytes else {
            return false
        }
        cloud.set(framed, forKey: bundleKey)
        return cloud.synchronize()
    }
}

// MARK: - Bonjour Handoff ("Send to Apple TV") & Multi-Device Sync Wire Envelope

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
    var seriesItem: StreamItem? = nil

    var playbackURL: URL? { URL(string: playbackURLString) }
}

nonisolated enum NearbySyncMessage: Equatable, Sendable {
    case credentials(ProviderCredentials)
    case handoff(HandoffPlaybackPayload)
    case companionCommand(CompanionCommand)
    case companionStatus(CompanionNowPlayingState)
    /// Sealed by `OzSyncSeal`.
    case syncExchange(Data)
    case deviceSetup(OzDeviceSetupPayload)
}

nonisolated struct NearbySyncEnvelope: Codable, Sendable {
    enum Kind: String, Codable, Sendable {
        case credentials
        case handoff
        case companionCommand
        case companionStatus
        case syncExchange
        case deviceSetup
    }

    var kind: Kind
    var credentials: ProviderCredentials?
    var handoff: HandoffPlaybackPayload?
    var companionCommand: CompanionCommand?
    var companionStatus: CompanionNowPlayingState?
    var sealedSync: Data?
    var deviceSetup: OzDeviceSetupPayload?

    static func encode(_ message: NearbySyncMessage) -> Data? {
        switch message {
        case .credentials(let creds):
            return try? JSONEncoder().encode(NearbySyncEnvelope(kind: .credentials, credentials: creds.normalized))
        case .handoff(let payload):
            return try? JSONEncoder().encode(NearbySyncEnvelope(kind: .handoff, handoff: payload))
        case .companionCommand(let cmd):
            return try? JSONEncoder().encode(NearbySyncEnvelope(kind: .companionCommand, companionCommand: cmd))
        case .companionStatus(let status):
            return try? JSONEncoder().encode(NearbySyncEnvelope(kind: .companionStatus, companionStatus: status))
        case .syncExchange(let sealed):
            return try? JSONEncoder().encode(NearbySyncEnvelope(kind: .syncExchange, sealedSync: sealed))
        case .deviceSetup(let setup):
            return try? JSONEncoder().encode(NearbySyncEnvelope(kind: .deviceSetup, deviceSetup: setup))
        }
    }

    static func decode(from data: Data) -> NearbySyncMessage? {
        let jsonData = OzSyncFrameCodec.hasMagicHeader(data)
            ? (OzSyncFrameCodec.decodePayload(fromFrame: data) ?? data)
            : data
        if let envelope = try? JSONDecoder().decode(NearbySyncEnvelope.self, from: jsonData) {
            switch envelope.kind {
            case .credentials:
                if let creds = envelope.credentials?.normalized, creds.isComplete {
                    return .credentials(creds)
                }
            case .handoff:
                if let handoff = envelope.handoff {
                    return .handoff(handoff)
                }
            case .companionCommand:
                if let cmd = envelope.companionCommand {
                    return .companionCommand(cmd)
                }
            case .companionStatus:
                if let status = envelope.companionStatus {
                    return .companionStatus(status)
                }
            case .syncExchange:
                if let sealed = envelope.sealedSync {
                    return .syncExchange(sealed)
                }
            case .deviceSetup:
                if let setup = envelope.deviceSetup, setup.credentials.normalized.isComplete {
                    return .deviceSetup(setup)
                }
            }
        }
        // Backwards-compatible fallback for older clients sending raw ProviderCredentials JSON
        if let rawCreds = try? JSONDecoder().decode(ProviderCredentials.self, from: jsonData).normalized,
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
    var playedAudioBuffers: UInt64 = 0
    var lostAudioBuffers: UInt64 = 0
    var selectedAudioTrack: String? = nil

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

nonisolated struct PlaybackDoctorTiming: Equatable, Sendable {
    private let startedAt: TimeInterval
    private(set) var firstPictureMilliseconds: Int?
    private(set) var reconnects = 0

    init(startedAt: TimeInterval = 0) {
        self.startedAt = startedAt
    }

    mutating func recordPicture(displayedCount: UInt64, uptime: TimeInterval) {
        guard displayedCount > 0, firstPictureMilliseconds == nil, startedAt > 0, uptime >= startedAt else { return }
        firstPictureMilliseconds = Int(((uptime - startedAt) * 1000).rounded())
    }

    mutating func recordReconnect() {
        reconnects += 1
    }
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

// MARK: - Live Rewind Prototype

// Prototype for authorized, unencrypted MPEG-TS samples. Not connected to provider playback.
nonisolated struct LiveRewindPrototype {
    enum Failure: Error, Equatable {
        case invalidBudget, invalidSegment, segmentExceedsBudget
    }

    struct Segment: Equatable, Sendable {
        let sequence: Int
        let duration: TimeInterval
        let data: Data

        var filename: String { "rewind-\(sequence).ts" }
    }

    struct Clip: Sendable {
        let segments: [Segment]
        let playlist: String
    }

    private let byteLimit: Int
    private let timeLimit: TimeInterval
    private var segments: [Segment] = []
    private(set) var bufferedBytes = 0
    private(set) var bufferedSeconds: TimeInterval = 0

    init(byteLimit: Int, timeLimit: TimeInterval) throws {
        guard byteLimit > 0, timeLimit.isFinite, timeLimit > 0, timeLimit <= 3600 else { throw Failure.invalidBudget }
        self.byteLimit = byteLimit
        self.timeLimit = timeLimit
    }

    mutating func append(_ segment: Segment) throws {
        let size = segment.data.count
        guard segment.sequence >= 0, segment.duration.isFinite, segment.duration > 0,
              size >= 188, size.isMultiple(of: 188) else { throw Failure.invalidSegment }
        guard size <= byteLimit, segment.duration <= timeLimit else { throw Failure.segmentExceedsBudget }
        guard stride(from: 0, to: size, by: 188).allSatisfy({ segment.data[segment.data.startIndex + $0] == 0x47 }) else {
            throw Failure.invalidSegment
        }

        if let latest = segments.last {
            if segment.sequence <= latest.sequence { return }
            if segment.sequence - latest.sequence != 1 {
                segments.removeAll()
                bufferedBytes = 0
                bufferedSeconds = 0
            }
        }
        while let oldest = segments.first,
              size > byteLimit - bufferedBytes || bufferedSeconds + segment.duration > timeLimit {
            segments.removeFirst()
            bufferedBytes -= oldest.data.count
            bufferedSeconds -= oldest.duration
        }
        segments.append(segment)
        bufferedBytes += size
        bufferedSeconds += segment.duration
    }

    func clip() -> Clip? {
        guard let first = segments.first, let longest = segments.map(\.duration).max() else { return nil }
        var lines = [
            "#EXTM3U",
            "#EXT-X-VERSION:3",
            "#EXT-X-TARGETDURATION:\(Int(ceil(longest)))",
            "#EXT-X-MEDIA-SEQUENCE:\(first.sequence)"
        ]
        for segment in segments {
            lines.append(String(format: "#EXTINF:%.3f,", locale: Locale(identifier: "en_US_POSIX"), segment.duration))
            lines.append(segment.filename)
        }
        lines.append("#EXT-X-ENDLIST")
        return Clip(segments: segments, playlist: lines.joined(separator: "\n") + "\n")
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

    static func search(
        query: String, imdbID: String? = nil, languageCode: String = "all", session: URLSession = .shared
    ) async -> [ExternalSubtitleResult] {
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
            let (data, response) = try await session.data(for: request)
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

    static func downloadToTempFile(
        from url: URL, preferredExtension: String = "srt", session: URLSession = .shared
    ) async throws -> URL {
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue("OzOTVPlayer v1.1", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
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
    var reportedMaxConnections: Int? = nil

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
        let reportedMax = Int(info.maxConnections ?? "").flatMap { $0 > 0 ? $0 : nil }
        let active = Int(info.activeCons ?? "") ?? 0
        let exp = info.expDate.flatMap(Double.init).map(Date.init(timeIntervalSince1970:))
        return XtreamAccountInfo(
            status: info.status ?? "Active",
            maxConnections: reportedMax ?? 1,
            activeConnections: active,
            expirationDate: exp,
            reportedMaxConnections: reportedMax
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
        guard let request = request(
            action: action, title: title, imdbID: imdbID, isEpisode: isEpisode, season: season, episode: episode,
            progressPercent: progressPercent, config: config
        ) else { return }
        _ = try? await URLSession.shared.data(for: request)
    }

    static func request(
        action: Action,
        title: String,
        imdbID: String?,
        isEpisode: Bool,
        season: Int?,
        episode: Int?,
        progressPercent: Double,
        config: TraktConfig
    ) -> URLRequest? {
        guard config.isReady,
              let url = URL(string: "https://api.trakt.tv/scrobble/\(action.rawValue)") else { return nil }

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

        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 8)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("2", forHTTPHeaderField: "trakt-api-version")
        req.setValue(config.clientID.trimmingCharacters(in: .whitespacesAndNewlines), forHTTPHeaderField: "trakt-api-key")
        req.setValue("Bearer \(config.accessToken.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        return req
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

