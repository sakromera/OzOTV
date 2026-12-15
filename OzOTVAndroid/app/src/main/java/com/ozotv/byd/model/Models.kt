package com.ozotv.byd.model

import kotlinx.serialization.Serializable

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
    val m3uUrl: String = ""
) {
    val accountKey: String
        get() = when (sourceType) {
            ProviderSourceType.DEMO -> "demo"
            ProviderSourceType.M3U -> "m3u:${m3uUrl.trim().lowercase()}"
            ProviderSourceType.XTREAM -> "xtream:${server.trim().trimEnd('/').lowercase()}:${username.trim().lowercase()}"
        }

    val isValid: Boolean
        get() = when (sourceType) {
            ProviderSourceType.DEMO -> true
            ProviderSourceType.M3U -> m3uUrl.trim().startsWith("http://") || m3uUrl.trim().startsWith("https://")
            ProviderSourceType.XTREAM -> (server.trim().startsWith("http://") || server.trim().startsWith("https://")) &&
                username.isNotBlank() && password.isNotBlank()
        }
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
    val tvArchive: Boolean = false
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
)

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
data class WatchHistoryEntry(
    val entryId: String,
    val section: LibrarySection,
    val item: StreamItem,
    val positionMs: Long,
    val durationMs: Long,
    val updatedAtMs: Long = System.currentTimeMillis(),
    val seriesId: String? = null,
    val seriesName: String? = null,
    val seasonNumber: Int? = null
) {
    val progressFraction: Float
        get() = if (durationMs > 0L) (positionMs.toFloat() / durationMs.toFloat()).coerceIn(0f, 1f) else 0f

    val isNearlyComplete: Boolean
        get() = durationMs > 0L && progressFraction >= 0.94f
}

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
    val avatarColorHex: Long = 0xFF00BCD4L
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

@Serializable
data class AppSettings(
    val theme: OzAccentTheme = OzAccentTheme.CYAN,
    val lowDataMode: LowDataMode = LowDataMode.AUTO,
    val autoPlayNextEpisode: Boolean = true,
    val parentalPin: String = "0000",
    val activeProviderId: String? = null,
    val activeProfileId: String = "profile-main",
    val carModeEnabled: Boolean? = null
)

@Serializable
data class ProfileDataBundle(
    val watchHistory: List<WatchHistoryEntry> = emptyList(),
    val favourites: List<SavedItemEntry> = emptyList(),
    val watchLater: List<SavedItemEntry> = emptyList()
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
    val seriesCategories: List<ProviderCategory>
)

data class PlaybackRequest(
    val section: LibrarySection,
    val item: StreamItem,
    val resolvedUrl: String,
    val startPositionMs: Long = 0L,
    val seriesId: String? = null,
    val seriesName: String? = null,
    val seasonNumber: Int? = null,
    val episodeQueue: List<StreamItem> = emptyList(),
    val lowDataLabel: String? = null,
    val usedLowDataSibling: Boolean = false
)
