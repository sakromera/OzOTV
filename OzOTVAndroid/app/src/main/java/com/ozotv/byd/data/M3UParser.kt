package com.ozotv.byd.data

import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.ProviderCategory
import com.ozotv.byd.model.StreamItem
import java.io.BufferedReader
import java.net.URI

data class M3UParseResult(
    val live: List<StreamItem>,
    val movies: List<StreamItem>,
    val series: List<StreamItem>,
    val liveCategories: List<ProviderCategory>,
    val movieCategories: List<ProviderCategory>,
    val seriesCategories: List<ProviderCategory>,
    val embeddedEpgUrl: String? = null
)

object M3UParser {
    private val vodExtensions = setOf("mp4", "mkv", "avi", "mov", "m4v", "wmv", "flv", "webm")
    private val attributeRegex = Regex("""([A-Za-z0-9_-]+)\s*=\s*"([^"]*)"""")
    private val episodeRegex = Regex("""\bS\d{1,2}\s?E\d{1,2}\b""", RegexOption.IGNORE_CASE)

    fun parse(rawText: String): M3UParseResult = parse(rawText.reader().buffered())

    /**
     * Streams M3U/M3U8 playlists line-by-line so large 50MB+ playlists don't multiply heap usage.
     */
    fun parse(reader: BufferedReader): M3UParseResult {
        var embeddedEpgUrl: String? = null
        val live = ArrayList<StreamItem>(128)
        val movies = ArrayList<StreamItem>(128)
        val series = ArrayList<StreamItem>(64)

        val liveCats = LinkedHashMap<String, String>()
        val movieCats = LinkedHashMap<String, String>()
        val seriesCats = LinkedHashMap<String, String>()

        var pendingAttrs: Map<String, String>? = null
        var pendingTitle: String? = null
        var pendingGroupOverride: String? = null
        var index = 0

        reader.forEachLine { rawLine ->
            val line = rawLine.trim()
            if (line.isEmpty()) return@forEachLine
            when {
                line.startsWith("#EXTM3U", ignoreCase = true) -> {
                    val attrs = parseAttributes(line)
                    if (embeddedEpgUrl == null) {
                        val rawEpg = attrs["url-tvg"] ?: attrs["x-tvg-url"] ?: attrs["tvg-url"]
                        val first = rawEpg?.split(",")?.firstOrNull()?.trim()
                        if (!first.isNullOrEmpty() && (first.startsWith("http://") || first.startsWith("https://"))) {
                            embeddedEpgUrl = first
                        }
                    }
                    return@forEachLine
                }
                line.startsWith("#EXTGRP:", ignoreCase = true) -> {
                    pendingGroupOverride = line.substringAfter(":").trim().ifEmpty { null }
                    return@forEachLine
                }
                line.startsWith("#EXTINF:", ignoreCase = true) -> {
                    val body = line.substringAfter(":")
                    val (header, title) = splitExtInf(body)
                    pendingAttrs = parseAttributes(header)
                    pendingTitle = title
                    return@forEachLine
                }
                line.startsWith("#") -> return@forEachLine
            }

            val lower = line.lowercase()
            val isSupportedScheme = lower.startsWith("http://") ||
                lower.startsWith("https://") ||
                lower.startsWith("rtmp://") ||
                lower.startsWith("rtsp://")
            if (!isSupportedScheme) {
                pendingAttrs = null
                pendingTitle = null
                pendingGroupOverride = null
                return@forEachLine
            }

            val attrs = pendingAttrs.orEmpty()
            val rawName = pendingTitle?.trim().orEmpty()
            val tvgName = attrs["tvg-name"]?.trim().orEmpty()
            val pathSegment = runCatching {
                URI(line).path?.substringAfterLast('/')?.ifBlank { null }
            }.getOrNull().orEmpty()

            val name = when {
                rawName.isNotEmpty() -> rawName
                tvgName.isNotEmpty() -> tvgName
                pathSegment.isNotEmpty() -> pathSegment
                else -> "Channel ${index + 1}"
            }

            val groupTitle = attrs["group-title"]?.trim()?.ifEmpty { null }
                ?: pendingGroupOverride?.ifEmpty { null }
                ?: "Uncategorized"

            val section = classify(name = name, group = groupTitle, url = line)
            val catId = categoryId(groupTitle, section)
            when (section) {
                LibrarySection.LIVE -> liveCats.putIfAbsent(catId, groupTitle)
                LibrarySection.MOVIES -> movieCats.putIfAbsent(catId, groupTitle)
                LibrarySection.SERIES -> seriesCats.putIfAbsent(catId, groupTitle)
            }

            index += 1
            val tvgId = attrs["tvg-id"]?.trim()?.ifEmpty { null }
            val logoUrl = attrs["tvg-logo"]?.trim()?.takeIf { it.startsWith("http://") || it.startsWith("https://") }
            val catchup = !attrs["catchup"].isNullOrBlank() ||
                (attrs["catchup-days"]?.toIntOrNull() ?: 0) > 0 ||
                !attrs["catchup-source"].isNullOrBlank()
            val ext = extractExtension(line)
            val itemId = "m3u-$index-${stableHash(line)}"

            val item = StreamItem(
                id = itemId,
                name = name,
                streamId = itemId,
                categoryId = catId,
                containerExtension = ext,
                directSource = line,
                artwork = logoUrl,
                epgChannelId = tvgId,
                tvArchive = catchup,
                tvArchiveDays = attrs["catchup-days"]?.toIntOrNull()?.takeIf { it > 0 },
                catchupSource = attrs["catchup-source"]?.ifBlank { null }
            )

            when (section) {
                LibrarySection.LIVE -> live.add(item)
                LibrarySection.MOVIES -> movies.add(item)
                LibrarySection.SERIES -> series.add(item)
            }

            pendingAttrs = null
            pendingTitle = null
            pendingGroupOverride = null
        }

        return M3UParseResult(
            live = live,
            movies = movies,
            series = series,
            liveCategories = liveCats.map { (id, title) -> ProviderCategory(id, title) },
            movieCategories = movieCats.map { (id, title) -> ProviderCategory(id, title) },
            seriesCategories = seriesCats.map { (id, title) -> ProviderCategory(id, title) },
            embeddedEpgUrl = embeddedEpgUrl
        )
    }

    private fun splitExtInf(body: String): Pair<String, String> {
        var inQuotes = false
        var lastComma = -1
        for (i in body.indices) {
            when (body[i]) {
                '"' -> inQuotes = !inQuotes
                ',' -> if (!inQuotes) lastComma = i
            }
        }
        if (lastComma < 0) return body to ""
        return body.substring(0, lastComma) to body.substring(lastComma + 1).trim()
    }

    private fun parseAttributes(text: String): Map<String, String> {
        val map = mutableMapOf<String, String>()
        for (match in attributeRegex.findAll(text)) {
            val key = match.groupValues[1].lowercase()
            val value = match.groupValues[2]
            map[key] = value
        }
        return map
    }

    private fun classify(name: String, group: String, url: String): LibrarySection {
        val lowerUrl = url.lowercase()
        val lowerGroup = group.lowercase()
        val ext = extractExtension(url)

        if (lowerUrl.contains("/series/") || episodeRegex.containsMatchIn(name) ||
            lowerGroup.contains("series") || lowerGroup.contains("tv show") || lowerGroup.contains("episodes")
        ) {
            return LibrarySection.SERIES
        }
        if (lowerUrl.contains("/movie/") || lowerUrl.contains("/vod/") ||
            (ext != null && ext in vodExtensions) ||
            lowerGroup.contains("movie") || lowerGroup.contains("vod") || lowerGroup.contains("cinema") || lowerGroup.contains("film")
        ) {
            return LibrarySection.MOVIES
        }
        return LibrarySection.LIVE
    }

    private fun extractExtension(url: String): String? {
        val clean = url.substringBefore('?').substringBefore('#')
        val lastSeg = clean.substringAfterLast('/')
        if (!lastSeg.contains('.')) return null
        val ext = lastSeg.substringAfterLast('.').lowercase()
        return ext.takeIf { it.length in 2..5 && it.all(Char::isLetterOrDigit) }
    }

    private fun categoryId(groupTitle: String, section: LibrarySection): String =
        "m3u-${section.name.lowercase().replaceFirstChar { it.uppercase() }}-${stableHash(groupTitle.lowercase())}"

    /** Must match the Swift M3UParser: synced favourites and lists refer to channels by these IDs. */
    private fun stableHash(value: String): String {
        var hash = 1469598103934665603uL
        for (b in value.toByteArray(Charsets.UTF_8)) {
            hash = hash xor b.toUByte().toULong()
            hash *= 1099511628211uL
        }
        return hash.toString(16)
    }
}
