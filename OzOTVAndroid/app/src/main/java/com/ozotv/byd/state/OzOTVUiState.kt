package com.ozotv.byd.state

import com.ozotv.byd.data.DemoCatalog
import com.ozotv.byd.data.LocalStore
import com.ozotv.byd.model.AccountInfo
import com.ozotv.byd.model.AppSettings
import com.ozotv.byd.model.EpgProgram
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.LowDataMode
import com.ozotv.byd.model.MediaInfoDetails
import com.ozotv.byd.model.PlaybackRequest
import com.ozotv.byd.model.ProfileDataBundle
import com.ozotv.byd.model.ProviderCategory
import com.ozotv.byd.model.ProviderProfile
import com.ozotv.byd.model.ProviderSwitchSummary
import com.ozotv.byd.model.SeriesDetails
import com.ozotv.byd.model.StreamItem
import com.ozotv.byd.model.UserProfile
import com.ozotv.byd.model.VehicleGear
import com.ozotv.byd.model.VehiclePlaybackMode
import com.ozotv.byd.model.WatchHistoryEntry

enum class NavTab(val title: String) {
    LOUNGE("Home"),
    LIVE("Live TV"),
    MOVIES("Movies"),
    SERIES("Series"),
    SEARCH("Search"),
    PROFILES("Profiles"),
    SETTINGS("Settings")
}

/**
 * Isolated 1-second timer flow so charging countdown ticks only recompose tiny timer pills
 * and never re-render the catalog grids, hero, or video player.
 */
data class ChargingTimerState(
    val remainingSec: Long? = null,
    val totalSec: Long? = null,
    val completed: Boolean = false
)

data class OzOTVUiState(
    val isTvDevice: Boolean = false,
    val isCarHardware: Boolean = false,
    val parkedConfirmed: Boolean = true,
    val drivingAudioOnlyMode: Boolean = false,
    val vehicleGear: VehicleGear = VehicleGear.UNKNOWN,
    val activeTab: NavTab = NavTab.LOUNGE,
    val settings: AppSettings = AppSettings(),
    val providers: List<ProviderProfile> = listOf(DemoCatalog.demoProvider),
    val activeProvider: ProviderProfile = DemoCatalog.demoProvider,
    val profiles: List<UserProfile> = LocalStore.defaultProfiles,
    val activeProfile: UserProfile = LocalStore.defaultProfiles.first(),
    val profileData: ProfileDataBundle = ProfileDataBundle(),
    val items: Map<LibrarySection, List<StreamItem>> = emptyMap(),
    val categories: Map<LibrarySection, List<ProviderCategory>> = emptyMap(),
    // Pre-computed O(1) indexes updated on Dispatchers.Default when catalog or profile changes.
    val visibleItems: Map<LibrarySection, List<StreamItem>> = emptyMap(),
    val visibleCategories: Map<LibrarySection, List<ProviderCategory>> = emptyMap(),
    val visibleItemsByCategory: Map<LibrarySection, Map<String, List<StreamItem>>> = emptyMap(),
    val watchHistoryByEntryId: Map<String, WatchHistoryEntry> = emptyMap(),
    val favouriteIds: Set<String> = emptySet(),
    val watchLaterIds: Set<String> = emptySet(),
    val accountInfo: AccountInfo? = null,
    val isLoading: Boolean = false,
    val statusMessage: String? = null,
    val errorMessage: String? = null,
    val lastSyncedAtMs: Long? = null,
    val isNetworkMetered: Boolean = false,
    val pairingUrl: String? = null,
    val pairingStatus: String? = null,
    val pairedProvider: ProviderProfile? = null,
    val selectedMovie: StreamItem? = null,
    val selectedMovieDetails: MediaInfoDetails? = null,
    val isLoadingMovieDetails: Boolean = false,
    val selectedSeries: StreamItem? = null,
    val selectedSeriesDetails: SeriesDetails? = null,
    val isLoadingSeriesDetails: Boolean = false,
    val activePlayback: PlaybackRequest? = null,
    val shortEpgByStreamId: Map<String, List<EpgProgram>> = emptyMap(),
    val isSwitchingProvider: Boolean = false,
    val providerSwitchSummary: ProviderSwitchSummary? = null,
    /** False only while saved settings/profile are read at launch; mutating actions are ignored until then. */
    val isHydrated: Boolean = true
) {
    val isCarModeEffective: Boolean
        get() = settings.carModeEnabled ?: isCarHardware

    val isVideoParked: Boolean
        get() = !isCarHardware || vehicleGear == VehicleGear.PARK

    val vehiclePlaybackMode: VehiclePlaybackMode
        get() = when {
            !isVideoParked && !settings.automaticDriveAudio -> VehiclePlaybackMode.PAUSED
            !isVideoParked || drivingAudioOnlyMode -> VehiclePlaybackMode.AUDIO_ONLY
            else -> VehiclePlaybackMode.VIDEO
        }

    val isLowDataEffective: Boolean
        get() = when (settings.lowDataMode) {
            LowDataMode.OFF -> false
            LowDataMode.ALWAYS_ON -> true
            LowDataMode.AUTO -> isNetworkMetered
        }

    fun filteredCategories(section: LibrarySection): List<ProviderCategory> =
        visibleCategories[section] ?: categories[section].orEmpty()

    fun filteredItems(section: LibrarySection): List<StreamItem> =
        visibleItems[section] ?: items[section].orEmpty()

    fun filteredItemsForCategory(section: LibrarySection, categoryId: String?): List<StreamItem> {
        if (categoryId == null) return filteredItems(section)
        return visibleItemsByCategory[section]?.get(categoryId).orEmpty()
    }

    fun isFavourite(section: LibrarySection, item: StreamItem): Boolean =
        item.entryId(section) in favouriteIds

    fun isWatchLater(section: LibrarySection, item: StreamItem): Boolean =
        item.entryId(section) in watchLaterIds

    fun historyEntry(section: LibrarySection, item: StreamItem): WatchHistoryEntry? =
        watchHistoryByEntryId[item.entryId(section)]

    fun resumePositionMs(section: LibrarySection, item: StreamItem): Long {
        val entry = watchHistoryByEntryId[item.entryId(section)] ?: return 0L
        return if (entry.isNearlyComplete) 0L else entry.positionMs
    }

    /** True when the episode was finished, either directly or via any history entry of the same series. */
    fun isEpisodeWatched(seriesId: String?, episodeId: String): Boolean {
        if (watchHistoryByEntryId["${LibrarySection.SERIES.name}-$episodeId"]?.isEpisodeWatched(episodeId) == true) return true
        if (seriesId.isNullOrBlank()) return false
        return profileData.watchHistory.any { it.seriesId == seriesId && it.isEpisodeWatched(episodeId) }
    }

    companion object {
        private val matureKeywords = listOf(
            "xxx", "adult", "18+", "porn", "erotic", "nsfw", "for adults", "onlyfans"
        )

        fun isAdultOrMatureCategory(name: String): Boolean {
            val lower = name.lowercase()
            return matureKeywords.any { lower.contains(it) }
        }

        fun kidsAllowedCategoryIds(sectionCategories: List<ProviderCategory>): Set<String> =
            sectionCategories.filterNot { isAdultOrMatureCategory(it.name) }.mapTo(HashSet()) { it.id }

        /**
         * Kids Mode admission. Uncategorised items fall back to title filtering; categorised items must belong to an
         * explicit non-mature category so a failed category fetch never fails open.
         */
        fun isKidsSafeItem(
            item: StreamItem,
            sectionCategories: List<ProviderCategory>,
            allowedCategoryIds: Set<String> = kidsAllowedCategoryIds(sectionCategories)
        ): Boolean {
            if (isAdultOrMatureCategory(item.name)) return false
            val categoryId = item.categoryId?.takeIf { it.isNotBlank() } ?: return true
            return categoryId in allowedCategoryIds
        }
    }
}
