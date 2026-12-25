package com.ozotv.byd.model

import com.ozotv.byd.discover.TasteProfile
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

@Serializable
enum class LibrarySection(val label: String) {
    LIVE("Live TV"),
    MOVIES("Movies"),
    SERIES("Series")
}

@Serializable
enum class ProviderSourceType {
    XTREAM,
    M3U,
    DEMO
}

@Serializable
data class ProviderProfile(
    val id: String,
    val name: String,
    val sourceType: ProviderSourceType,
    val server: String = "",
    val username: String = "",
    val password: String = "",
    val m3uUrl: String = "",
    /** The user's own XMLTV guide; empty to use the provider's. */
    val guideUrl: String = ""
) {
    val accountKey: String
        get() = when (sourceType) {
            ProviderSourceType.DEMO -> "demo"
            ProviderSourceType.M3U -> "m3u:${normalizeUrlPreservePathCase(m3uUrl)}"
            ProviderSourceType.XTREAM -> "xtream:${normalizeUrlPreservePathCase(server)}:${username.trim()}"
        }

    private val endpoint: String
        get() = if (sourceType == ProviderSourceType.M3U) m3uUrl.trim() else server.trim()

    val defaultName: String
        get() = endpoint.toHttpUrlOrNull()?.host ?: if (sourceType == ProviderSourceType.M3U) "M3U Playlist" else "Xtream Provider"

    fun hasSameConnection(other: ProviderProfile): Boolean =
        copy(id = other.id, name = other.name) == other

    val savedIdentity: Triple<ProviderSourceType, String, String>
        get() {
            val url = endpoint.toHttpUrlOrNull()
            val canonical = url?.newBuilder()?.fragment(null)?.apply {
                if (sourceType == ProviderSourceType.XTREAM) {
                    encodedPath(url.encodedPath.trimEnd('/').ifEmpty { "/" })
                }
            }?.toString() ?: endpoint
            return Triple(sourceType, canonical, if (sourceType == ProviderSourceType.XTREAM) username.trim() else "")
        }

    val connectionLabel: String
        get() {
            val url = endpoint.toHttpUrlOrNull()
            val address = url?.let { "${it.scheme}://${it.host}:${it.port}" }.orEmpty()
            return when (sourceType) {
                ProviderSourceType.DEMO -> "Built-in demo streams"
                ProviderSourceType.M3U -> "M3U · $address"
                ProviderSourceType.XTREAM -> "Xtream · $address · $username"
            }
        }

    companion object {
        fun migrateSaved(providers: List<ProviderProfile>, selectedId: String?): List<ProviderProfile> =
            providers.groupBy { it.savedIdentity }.values.map { matches ->
                matches.firstOrNull { it.id == selectedId } ?: matches.first()
            }

        fun saveError(profile: ProviderProfile, original: ProviderProfile?, saved: List<ProviderProfile>): String? =
            profile.validationError ?: when {
                original != null && original !in saved -> "This provider changed. Close the form and open it again."
                saved.any { it.id != original?.id && it.savedIdentity == profile.savedIdentity } ->
                    "This connection is already saved. Use Edit on its row to change it."
                else -> null
            }

        /** Normalizes only case-insensitive URL components (scheme & host), preserving path & query case. */
        fun normalizeUrlPreservePathCase(raw: String): String {
            val trimmed = raw.trim()
            if (trimmed.isEmpty()) return ""
            val uri = runCatching { java.net.URI(trimmed) }.getOrNull() ?: return trimmed.trimEnd('/')
            val scheme = uri.scheme?.lowercase() ?: return trimmed.trimEnd('/')
            val host = uri.host?.lowercase() ?: return trimmed.trimEnd('/')
            val portPart = if (uri.port != -1) ":${uri.port}" else ""
            val rawPath = uri.rawPath.orEmpty()
            val cleanPath = if (rawPath == "/") "" else rawPath.trimEnd('/')
            val queryPart = uri.rawQuery?.let { "?$it" }.orEmpty()
            return "$scheme://$host$portPart$cleanPath$queryPart"
        }
    }

    val validationError: String?
        get() = when {
            sourceType == ProviderSourceType.DEMO -> null
            !(endpoint.startsWith("http://", ignoreCase = true) || endpoint.startsWith("https://", ignoreCase = true)) ||
                endpoint.any { it.isWhitespace() } || endpoint.toHttpUrlOrNull() == null ->
                if (sourceType == ProviderSourceType.M3U) "Enter a playlist link that starts with http:// or https://."
                else "Enter a server address that starts with http:// or https://."
            sourceType == ProviderSourceType.XTREAM && username.isBlank() -> "Enter the username from your provider."
            sourceType == ProviderSourceType.XTREAM && password.isEmpty() -> "Enter the password from your provider."
            else -> null
        }

    val isValid: Boolean get() = validationError == null
}

@Serializable
data class ProviderCategory(
    val id: String,
    val name: String
)

@Serializable
data class StreamItem(
    val id: String,
    val name: String,
    val streamId: String? = null,
    val categoryId: String? = null,
    val containerExtension: String? = null,
    val episodeNumber: Int? = null,
    val directSource: String? = null,
    val artwork: String? = null,
    val backdrop: String? = null,
    val rating: Double? = null,
    val addedTimestamp: Long? = null,
    val releaseYear: Int? = null,
    val genreText: String? = null,
    val epgChannelId: String? = null,
    val tvArchive: Boolean = false,
    val tvArchiveDays: Int? = null,
    /** How this channel's playlist says to build a catch-up link. */
    val catchupSource: String? = null
) {
    fun entryId(section: LibrarySection): String = "${section.name}-$id"

    fun episodeTitle(fallbackIndex: Int? = null): String {
        val trimmed = name.trim()
        if (trimmed.isNotEmpty() && trimmed != "Untitled") return trimmed
        val num = episodeNumber ?: fallbackIndex
        return if (num != null) "Episode $num" else "Episode"
    }
}

@Serializable
data class MediaInfoDetails(
    val title: String,
    val plot: String? = null,
    val cast: String? = null,
    val director: String? = null,
    val genre: String? = null,
    val releaseYear: String? = null,
    val rating: String? = null,
    val duration: String? = null,
    val artwork: String? = null,
    val backdrop: String? = null
)

@Serializable
data class SeasonBundle(
    val seasonNumber: Int,
    val episodes: List<StreamItem>
)

@Serializable
data class SeriesDetails(
    val seriesId: String,
    val title: String,
    val plot: String? = null,
    val genre: String? = null,
    val cast: String? = null,
    val director: String? = null,
    val releaseYear: String? = null,
    val rating: String? = null,
    val artwork: String? = null,
    val backdrop: String? = null,
    val seasons: List<SeasonBundle> = emptyList()
) {
    val allEpisodes: List<StreamItem> get() = seasons.sortedBy { it.seasonNumber }.flatMap { it.episodes }
    val seasonByEpisodeId: Map<String, Int>
        get() = seasons.flatMap { season -> season.episodes.map { it.id to season.seasonNumber } }.toMap()
}

@Serializable
data class EpgProgram(
    val id: String,
    val title: String,
    val description: String? = null,
    val startEpochSec: Long,
    val endEpochSec: Long
) {
    fun isNow(nowSec: Long = System.currentTimeMillis() / 1000L): Boolean =
        nowSec in startEpochSec until endEpochSec

    fun progress(nowSec: Long = System.currentTimeMillis() / 1000L): Float {
        val total = (endEpochSec - startEpochSec).coerceAtLeast(1L)
        return ((nowSec - startEpochSec).toFloat() / total.toFloat()).coerceIn(0f, 1f)
    }
}

@Serializable
data class AccountInfo(
    val status: String = "Active",
    val expDateEpochSec: Long? = null,
    val activeConnections: Int? = null,
    val maxConnections: Int? = null,
    val isTrial: Boolean = false
)

@Serializable
data class SavedItemEntry(
    val entryId: String,
    val section: LibrarySection,
    val item: StreamItem,
    val savedAtMs: Long = System.currentTimeMillis()
)

@Serializable
data class UserProfile(
    val id: String,
    val name: String,
    val isKids: Boolean = false,
    val avatarColorHex: Long = 0xFF00BCD4L,
    // Kept from the iPhone and Apple TV apps so syncing doesn't change how the profile looks there.
    val avatarSymbol: String? = null,
    val accentTheme: String? = null,
    val maxRating: String? = null
)

@Serializable
enum class OzAccentTheme(val displayName: String) {
    CYAN("Cyan"),
    CRIMSON("Crimson"),
    AMBER("Amber"),
    EMERALD("Emerald")
}

@Serializable
enum class LowDataMode(val displayName: String, val subtitle: String) {
    OFF("Off", "Full available quality"),
    AUTO("Auto (Hotspot)", "480p cap & SD variants on metered networks"),
    ALWAYS_ON("Always On", "Save mobile data on every stream")
}

enum class VehicleGear {
    UNKNOWN, PARK, NOT_PARKED;

    companion object {
        internal fun fromDiLink5(value: Int?): VehicleGear = when (value) {
            1 -> PARK
            2, 3, 4 -> NOT_PARKED
            else -> UNKNOWN
        }

        internal fun fromAssist(value: String?): VehicleGear = when (value) {
            "P" -> PARK
            "R", "N", "D" -> NOT_PARKED
            else -> UNKNOWN
        }
    }
}

enum class VehiclePlaybackMode { VIDEO, AUDIO_ONLY, PAUSED }

@Serializable
data class AppSettings(
    /** "system" or one of [com.ozotv.byd.l10n.L10n.languages]. */
    val appLanguage: String = "system",
    val theme: OzAccentTheme = OzAccentTheme.CYAN,
    val lowDataMode: LowDataMode = LowDataMode.AUTO,
    val autoPlayNextEpisode: Boolean = true,
    val parentalPin: String = "0000",
    val activeProviderId: String? = null,
    val activeProfileId: String = "profile-main",
    val carModeEnabled: Boolean? = null,
    val automaticDriveAudio: Boolean = true,
    /** Live buffer presets: 600, 1500, 3000, 5000 ms. */
    val liveBufferMs: Int = 1500,
    val skipStepSeconds: Int = 30,
    val defaultCategorySortAlpha: Boolean = false,
    /** "system", "off", or an ISO 639-1 code such as "en", "ar", "fr", "es", "de", "tr". */
    val preferredAudioLanguage: String = "system",
    val preferredSubtitleLanguage: String = "off",
    /** "small", "medium", or "large". */
    val subtitleSize: String = "medium",
    /** "white", "yellow" or "cyan". */
    val subtitleColor: String = "white",
    /** 0 (none) to 255 (solid). */
    val subtitleBackground: Int = 128,
    /** One of [START_SCREENS]. */
    val startScreen: String = "home",
    val deviceSyncEnabled: Boolean = true,
    val downloadOnMobileData: Boolean = false,
    val showDiscover: Boolean = false
) {
    companion object {
        const val DEFAULT_PARENTAL_PIN = "0000"
        val START_SCREENS = setOf("home", "live", "movies", "series", "favourites", "lastChannel")
        val LIVE_BUFFER_PRESETS_MS: List<Int> = listOf(600, 1500, 3000, 5000)
    }
}

@Serializable
data class ChannelList(val id: String, val name: String, val channelIds: List<String> = emptyList(), val updatedAtMs: Long = 0L)

@Serializable
data class ProfileDataBundle(
    val watchHistory: List<WatchHistoryEntry> = emptyList(),
    val favourites: List<SavedItemEntry> = emptyList(),
    val watchLater: List<SavedItemEntry> = emptyList(),
    /** When the user last changed favourites; 0 if they never did since this was tracked. */
    val favouritesUpdatedAtMs: Long = 0L,
    val watchLaterUpdatedAtMs: Long = 0L,
    /** Channel ID to when it was last watched. */
    val recentChannelsMs: Map<String, Long> = emptyMap(),
    /** True once this profile has been exchanged with another device. */
    val isSyncedProfile: Boolean = false,
    val historyClearedAtMs: Long? = null,
    /** Titles removed from history, with when, so another device's older copy can't bring them back. */
    val historyDeletedAtMs: Map<String, Long> = emptyMap(),
    /** Entry IDs of finished movies and series. */
    val watchedIds: Set<String> = emptySet(),
    /** Entry IDs the user asked not to see again. */
    val dismissedIds: Set<String> = emptySet(),
    val channelLists: List<ChannelList> = emptyList(),
    val channelListsUpdatedAtMs: Long = 0L,
    /** Category keys such as "LIVE-12". */
    val hiddenCategories: Set<String> = emptySet(),
    val hiddenCategoriesUpdatedAtMs: Long = 0L,
    val pinnedCategories: Set<String> = emptySet(),
    val pinnedCategoriesUpdatedAtMs: Long = 0L,
    val taste: TasteProfile = TasteProfile(),
    val newEpisodeAlerts: List<NewEpisodeAlert> = emptyList(),
    val newEpisodeAlertsUpdatedAtMs: Long = 0L,
    val knownEpisodeCounts: Map<String, Int> = emptyMap(),
    val episodeChecks: Map<String, SeriesEpisodeCheck> = emptyMap()
) {
    val isInUse: Boolean get() = isSyncedProfile || watchHistory.isNotEmpty() || favourites.isNotEmpty() || watchLater.isNotEmpty()

    /** Most recent first. */
    val recentChannelIds: List<String> get() = recentChannelsMs.entries.sortedByDescending { it.value }.map { it.key }

    companion object {
        fun trimmedRecent(channels: Map<String, Long>): Map<String, Long> =
            if (channels.size <= 30) channels else channels.entries.sortedByDescending { it.value }.take(30).associate { it.key to it.value }
    }
}

/** What syncing with the user's other devices needs to remember between runs. */
@Serializable
data class SyncMemory(
    val deviceId: String = "",
    val profilesUpdatedAtMs: Long = 0L,
    val settingsUpdatedAtMs: Long = 0L,
    val sharedSettings: JsonObject? = null,
    val deletedProfiles: JsonObject = JsonObject(emptyMap()),
    val lastSyncedAtMs: Long = 0L,
    val lastPeerName: String? = null,
    /** IDs of devices the user has synced with by hand. Only these get data automatically. */
    val knownPeers: Set<String> = emptySet()
)

@Serializable
data class CachedLibrarySnapshot(
    val accountKey: String,
    val savedAtMs: Long,
    val live: List<StreamItem>,
    val movies: List<StreamItem>,
    val series: List<StreamItem>,
    val liveCategories: List<ProviderCategory>,
    val movieCategories: List<ProviderCategory>,
    val seriesCategories: List<ProviderCategory>,
    val guideUrl: String? = null,
    /** 1 for playlists saved before their channel IDs matched the Apple apps. */
    val idVersion: Int = 1
) {
    fun hasCurrentIds(sourceType: ProviderSourceType) = sourceType != ProviderSourceType.M3U || idVersion >= ID_VERSION

    companion object {
        const val ID_VERSION = 2
    }
}

data class PlaybackRequest(
    val section: LibrarySection,
    val item: StreamItem,
    val resolvedUrl: String,
    val startPositionMs: Long = 0L,
    val seriesId: String? = null,
    val seriesName: String? = null,
    val seasonNumber: Int? = null,
    val episodeQueue: List<StreamItem> = emptyList(),
    val series: StreamItem? = null,
    val seasonByEpisodeId: Map<String, Int> = emptyMap(),
    /** False while [episodeQueue] may be missing episodes, so finishing it can't mark the whole series watched. */
    val hasFullSeriesQueue: Boolean = false,
    val lowDataLabel: String? = null,
    val usedLowDataSibling: Boolean = false,
    val providerAccountKey: String = "",
    val profileId: String = "",
    val liveHlsFallbackUrl: String? = null,
    /** Plays a downloaded file, so no connection is used. */
    val isOffline: Boolean = false,
    /** The programme being watched after it aired. */
    val catchUp: EpgProgram? = null
) {
    /** False when the queue only holds downloads and [next] may not be the episode that comes directly after this one. */
    fun mayFollow(next: StreamItem): Boolean {
        if (!isOffline || hasFullSeriesQueue) return true
        val number = item.episodeNumber ?: return true
        val nextNumber = next.episodeNumber ?: return true
        val season = seasonByEpisodeId[item.id] ?: seasonNumber
        val nextSeason = seasonByEpisodeId[next.id] ?: season
        // Without the full list there's no telling where a season ends.
        return nextSeason == season && nextNumber == number + 1
    }
}

enum class ProviderSwitchAction {
    KEEP,
    ATTACH_TO_PROVIDER,
    RECALCULATE,
    CLEAR
}

enum class ProviderDataSurface {
    PREFERENCES_AND_PROFILES,
    FAVOURITES,
    WATCH_LATER,
    WATCH_HISTORY_AND_CONTINUE_WATCHING,
    CATALOG_AND_EPG_CACHE
}

data class ProviderSurfacePolicy(
    val surface: ProviderDataSurface,
    val action: ProviderSwitchAction,
    val plainLanguageRule: String
)

object ProviderSwitchPolicy {
    val rules: List<ProviderSurfacePolicy> = listOf(
        ProviderSurfacePolicy(
            surface = ProviderDataSurface.PREFERENCES_AND_PROFILES,
            action = ProviderSwitchAction.KEEP,
            plainLanguageRule = "App settings, theme, low-data mode, parental PIN, and profiles stay intact."
        ),
        ProviderSurfacePolicy(
            surface = ProviderDataSurface.FAVOURITES,
            action = ProviderSwitchAction.ATTACH_TO_PROVIDER,
            plainLanguageRule = "Favourites stay attached to each provider (restored if you switch back; deleted if you remove that provider)."
        ),
        ProviderSurfacePolicy(
            surface = ProviderDataSurface.WATCH_LATER,
            action = ProviderSwitchAction.ATTACH_TO_PROVIDER,
            plainLanguageRule = "Watch Later stays attached to each provider (restored if you switch back; deleted if you remove that provider)."
        ),
        ProviderSurfacePolicy(
            surface = ProviderDataSurface.WATCH_HISTORY_AND_CONTINUE_WATCHING,
            action = ProviderSwitchAction.ATTACH_TO_PROVIDER,
            plainLanguageRule = "Watch history and Continue Watching stay attached to each provider (restored if you switch back; deleted if you remove that provider)."
        ),
        ProviderSurfacePolicy(
            surface = ProviderDataSurface.CATALOG_AND_EPG_CACHE,
            action = ProviderSwitchAction.CLEAR,
            plainLanguageRule = "Short EPG cache and open player/detail views from the previous provider were cleared."
        )
    )

    fun rule(surface: ProviderDataSurface): ProviderSurfacePolicy =
        rules.first { it.surface == surface }
}

data class ProviderSwitchSummary(
    val targetProviderName: String,
    val restoredFavouritesCount: Int = 0,
    val restoredWatchLaterCount: Int = 0,
    val restoredHistoryCount: Int = 0,
    val prunedUnavailableCount: Int = 0,
    val clearedEpgCount: Int = 0
) {
    val headline: String
        get() = "Switched to $targetProviderName"

    val details: List<String>
        get() {
            val lines = mutableListOf<String>()
            lines.add("Kept: your settings, theme, low-data mode, parental PIN, and user profiles.")
            val restoredParts = mutableListOf<String>()
            if (restoredFavouritesCount > 0) {
                restoredParts.add("$restoredFavouritesCount favourite${if (restoredFavouritesCount == 1) "" else "s"}")
            }
            if (restoredWatchLaterCount > 0) {
                restoredParts.add("$restoredWatchLaterCount Watch Later item${if (restoredWatchLaterCount == 1) "" else "s"}")
            }
            if (restoredHistoryCount > 0) {
                restoredParts.add("$restoredHistoryCount watch history item${if (restoredHistoryCount == 1) "" else "s"}")
            }
            if (restoredParts.isNotEmpty()) {
                lines.add("Loaded for this provider: ${restoredParts.joinToString(", ")}.")
            } else {
                lines.add("Favourites, Watch Later, and watch history are saved per provider — this provider starts fresh, and your previous provider's lists remain attached to it if you switch back.")
            }
            if (prunedUnavailableCount > 0) {
                lines.add("Removed $prunedUnavailableCount unavailable item${if (prunedUnavailableCount == 1) "" else "s"} no longer offered by this provider.")
            }
            if (clearedEpgCount > 0) {
                lines.add("Cleared cached EPG guide data from the previous provider.")
            }
            return lines
        }
}

object ProviderCatalogReconciler {
    data class ReconciledBundle(
        val bundle: ProfileDataBundle,
        val prunedCount: Int
    )

    data class CatalogLookup(
        val byId: Map<LibrarySection, Map<String, StreamItem>>,
        val byUniqueDirectUrl: Map<LibrarySection, Map<String, StreamItem>>
    )

    fun buildLookup(items: Map<LibrarySection, List<StreamItem>>): CatalogLookup {
        val byId = HashMap<LibrarySection, Map<String, StreamItem>>(items.size)
        val byUniqueUrl = HashMap<LibrarySection, Map<String, StreamItem>>(items.size)
        for ((section, list) in items) {
            val map = HashMap<String, StreamItem>(list.size * 2)
            val urlCounts = HashMap<String, Int>()
            val urlFirst = HashMap<String, StreamItem>()
            for (item in list) {
                map.putIfAbsent(item.id, item)
                val sid = item.streamId
                if (!sid.isNullOrBlank()) {
                    map.putIfAbsent(sid, item)
                }
                val direct = item.directSource
                if (!direct.isNullOrBlank()) {
                    urlCounts[direct] = (urlCounts[direct] ?: 0) + 1
                    urlFirst.putIfAbsent(direct, item)
                }
            }
            val uniqueMap = HashMap<String, StreamItem>()
            for ((url, count) in urlCounts) {
                if (count == 1) {
                    urlFirst[url]?.let { uniqueMap[url] = it }
                }
            }
            byId[section] = map
            byUniqueUrl[section] = uniqueMap
        }
        return CatalogLookup(byId, byUniqueUrl)
    }

    fun indexCatalog(items: Map<LibrarySection, List<StreamItem>>): Map<LibrarySection, Map<String, StreamItem>> =
        buildLookup(items).byId

    fun findInCatalog(
        section: LibrarySection,
        item: StreamItem,
        lookup: CatalogLookup
    ): StreamItem? {
        val map = lookup.byId[section]
        val byKey = map?.get(item.id) ?: item.streamId?.let { map?.get(it) }
        if (byKey != null) return byKey
        // Unambiguous exact directSource URL fallback so M3U row reordering never loses bookmarks/history within the same provider.
        val direct = item.directSource
        if (!direct.isNullOrBlank()) {
            return lookup.byUniqueDirectUrl[section]?.get(direct)
        }
        return null
    }

    fun findInCatalog(
        section: LibrarySection,
        item: StreamItem,
        index: Map<LibrarySection, Map<String, StreamItem>>
    ): StreamItem? {
        val map = index[section] ?: return null
        return map[item.id] ?: item.streamId?.let { map[it] }
    }

    fun reconcileBundle(
        bundle: ProfileDataBundle,
        catalog: Map<LibrarySection, List<StreamItem>>,
        prebuiltLookup: CatalogLookup? = null
    ): ReconciledBundle {
        val hasCatalog = catalog.values.any { it.isNotEmpty() }
        if (!hasCatalog) return ReconciledBundle(bundle, 0)
        val lookup = prebuiltLookup ?: buildLookup(catalog)
        var pruned = 0

        val keptFavs = ArrayList<SavedItemEntry>(bundle.favourites.size)
        for (fav in bundle.favourites) {
            val fresh = findInCatalog(fav.section, fav.item, lookup)
            if (fresh != null) {
                keptFavs.add(fav.copy(entryId = fresh.entryId(fav.section), item = fresh))
            } else {
                pruned++
            }
        }

        val keptWatchLater = ArrayList<SavedItemEntry>(bundle.watchLater.size)
        for (wl in bundle.watchLater) {
            val fresh = findInCatalog(wl.section, wl.item, lookup)
            if (fresh != null) {
                keptWatchLater.add(wl.copy(entryId = fresh.entryId(wl.section), item = fresh))
            } else {
                pruned++
            }
        }

        val keptHistory = ArrayList<WatchHistoryEntry>(bundle.watchHistory.size)
        for (entry in WatchHistory.migrateLegacy(bundle.watchHistory)) {
            val fresh = findInCatalog(entry.section, entry.item, lookup)
            if (fresh != null) {
                keptHistory.add(entry.copy(entryId = fresh.entryId(entry.section), item = fresh))
            } else {
                pruned++
            }
        }

        return ReconciledBundle(
            bundle = bundle.copy(
                watchHistory = dedupeHistory(keptHistory),
                favourites = dedupeSaved(keptFavs),
                watchLater = dedupeSaved(keptWatchLater)
            ),
            prunedCount = pruned
        )
    }

    /** Removes duplicate entryIds (keeps the newest) so persisted lists never produce duplicate Compose keys. */
    fun dedupeBundle(bundle: ProfileDataBundle): ProfileDataBundle {
        // Channels used to share the history list, where zapping could push out series and movies.
        val (channels, titles) = bundle.watchHistory.partition { it.section == LibrarySection.LIVE }
        val history = dedupeHistory(WatchHistory.migrateLegacy(titles))
        val recent = ProfileDataBundle.trimmedRecent(channels.associate { it.item.id to it.updatedAtMs } + bundle.recentChannelsMs)
        val favourites = dedupeSaved(bundle.favourites)
        val watchLater = dedupeSaved(bundle.watchLater)
        return bundle.copy(watchHistory = history, favourites = favourites, watchLater = watchLater, recentChannelsMs = recent)
    }

    /** Collapses entries that reconcile to the same entryId (unique Compose keys), keeping episode changes from both. */
    private fun dedupeHistory(entries: List<WatchHistoryEntry>): List<WatchHistoryEntry> =
        if (entries.distinctBy { it.entryId }.size == entries.size) entries
        else WatchHistory.merge(entries, null, emptyMap(), emptyList(), null, emptyMap(), entries.size).entries

    private fun dedupeSaved(entries: List<SavedItemEntry>): List<SavedItemEntry> {
        val slotById = HashMap<String, Int>(entries.size * 2)
        val out = ArrayList<SavedItemEntry>(entries.size)
        for (entry in entries) {
            val slot = slotById[entry.entryId]
            if (slot == null) {
                slotById[entry.entryId] = out.size
                out.add(entry)
            } else if (entry.savedAtMs > out[slot].savedAtMs) {
                out[slot] = entry
            }
        }
        return out
    }
}
