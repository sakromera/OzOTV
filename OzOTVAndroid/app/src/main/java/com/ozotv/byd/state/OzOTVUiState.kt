package com.ozotv.byd.state

import com.ozotv.byd.data.DemoCatalog
import com.ozotv.byd.data.DownloadEntry
import com.ozotv.byd.data.Downloads
import com.ozotv.byd.data.LocalStore
import com.ozotv.byd.guide.ProgramReminder
import com.ozotv.byd.model.AccountInfo
import com.ozotv.byd.model.AppSettings
import com.ozotv.byd.model.EpgProgram
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.LowDataMode
import com.ozotv.byd.model.MediaInfoDetails
import com.ozotv.byd.model.NewEpisodeAlert
import com.ozotv.byd.model.PlaybackRequest
import com.ozotv.byd.model.ProfileDataBundle
import com.ozotv.byd.model.ProviderCategory
import com.ozotv.byd.model.ProviderProfile
import com.ozotv.byd.model.ProviderSwitchSummary
import com.ozotv.byd.model.SeriesDetails
import com.ozotv.byd.model.SavedItemEntry
import com.ozotv.byd.model.StreamItem
import com.ozotv.byd.model.UserProfile
import com.ozotv.byd.model.VehicleGear
import com.ozotv.byd.model.VehiclePlaybackMode
import com.ozotv.byd.model.WatchHistory
import com.ozotv.byd.model.WatchHistoryEntry

/** Subtitles from a search, kept as text so their timing can be changed. */
data class DownloadedSubtitle(val file: java.io.File, val text: String, val format: String, val language: String, val delayMs: Long = 0L)

enum class NavTab(val title: String) {
    LOUNGE("Home"),
    DISCOVER("Discover"),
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

data class NewEpisodeCard(val alert: NewEpisodeAlert, val series: StreamItem, val entry: WatchHistoryEntry?)

data class UpNext(
    val current: WatchHistoryEntry?,
    val newEpisodes: List<NewEpisodeCard>,
    val others: List<WatchHistoryEntry>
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
    val downloads: List<DownloadEntry> = emptyList(),
    val reminders: List<ProgramReminder> = emptyList(),
    val isSyncingDevices: Boolean = false,
    val devicesSyncedAtMs: Long = 0L,
    val devicesSyncedWith: String? = null,
    val devicesSyncError: String? = null,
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
    fun download(section: LibrarySection, itemId: String): DownloadEntry? =
        if (downloads.isEmpty()) null else Downloads.idFor(activeProvider.accountKey, section, itemId).let { id -> downloads.firstOrNull { it.id == id } }

    /** Downloads this profile may see. */
    val visibleDownloads: List<DownloadEntry>
        get() = if (!activeProfile.isKids) downloads else downloads.filter {
            it.accountKey == activeProvider.accountKey && allows(it.section, it.item) && (it.series == null || allows(it.section, it.series))
        }

    private val kidsCategoryIds by lazy { LibrarySection.entries.associateWith { kidsAllowedCategoryIds(categories[it].orEmpty()) } }

    /** Whether this profile may see [item]. Lists synced from another device can hold titles that Kids mode hides here. */
    fun allows(section: LibrarySection, item: StreamItem): Boolean =
        !activeProfile.isKids || isKidsSafeItem(item, categories[section].orEmpty(), kidsCategoryIds[section].orEmpty())

    val visibleFavourites: List<SavedItemEntry> get() = profileData.favourites.filter { allows(it.section, it.item) }
    val visibleWatchLater: List<SavedItemEntry> get() = profileData.watchLater.filter { allows(it.section, it.item) }

    /** Discover is off until the user turns it on. */
    val visibleTabs: List<NavTab> get() = NavTab.entries.filter { it != NavTab.DISCOVER || settings.showDiscover }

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

    /** Every category this profile may see, including the ones the user hid. */
    fun allCategories(section: LibrarySection): List<ProviderCategory> =
        visibleCategories[section] ?: categories[section].orEmpty()

    /** Pinned categories first, without the ones the user hid. */
    fun filteredCategories(section: LibrarySection): List<ProviderCategory> {
        val all = allCategories(section)
        val hidden = profileData.hiddenCategories
        val pinned = profileData.pinnedCategories
        if (hidden.isEmpty() && pinned.isEmpty()) return all
        return all.filter { "${section.name}-${it.id}" !in hidden }.sortedByDescending { "${section.name}-${it.id}" in pinned }
    }

    fun filteredItems(section: LibrarySection): List<StreamItem> =
        HiddenCategoryFilter.apply(section, visibleItems[section] ?: items[section].orEmpty(), profileData.hiddenCategories, allCategories(section))

    /** [filter] is null for every channel, one of the constants below, "list:" and a list ID, or a category ID. */
    fun liveChannels(filter: String?): List<StreamItem> {
        val ids = when {
            filter == FAVOURITES -> profileData.favourites.filter { it.section == LibrarySection.LIVE }.map { it.item.id }
            filter == RECENT -> profileData.recentChannelIds
            filter?.startsWith(LIST_PREFIX) == true ->
                profileData.channelLists.firstOrNull { it.id == filter.removePrefix(LIST_PREFIX) }?.channelIds.orEmpty()
            else -> return filteredItemsForCategory(LibrarySection.LIVE, filter)
        }
        val wanted = ids.toHashSet()
        val found = (visibleItems[LibrarySection.LIVE] ?: items[LibrarySection.LIVE].orEmpty()).filter { it.id in wanted }.associateBy { it.id }
        return ids.mapNotNull(found::get)
    }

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

    fun seriesEntry(seriesId: String?): WatchHistoryEntry? =
        seriesId?.let { watchHistoryByEntryId["${LibrarySection.SERIES.name}-$it"] }

    /** Pass [seriesId] when [item] is an episode. */
    fun resumePositionMs(section: LibrarySection, item: StreamItem, seriesId: String? = null): Long =
        (seriesEntry(seriesId) ?: watchHistoryByEntryId[item.entryId(section)])?.resumeMs(item.id) ?: 0L

    fun isEpisodeWatched(seriesId: String?, episodeId: String): Boolean =
        seriesEntry(seriesId)?.isEpisodeWatched(episodeId) == true

    /** What Home shows: the title being watched, then new episodes, then everything else in progress. */
    fun upNext(): UpNext {
        val hidden = profileData.dismissedIds
        val alerts = profileData.newEpisodeAlerts.filter {
            "${LibrarySection.SERIES.name}-${it.seriesId}" !in hidden && it.isVisible(seriesEntry(it.seriesId))
        }
        val entries = WatchHistory.continueWatching(profileData.watchHistory).filter {
            it.entryId !in hidden && allows(it.section, it.item) && (it.episode == null || allows(it.section, it.episode))
        }
        // A queued new episode gets its own card, so it never takes the spot of what the user is watching.
        val announced = alerts.filter { it.episodeId != null }.mapTo(HashSet()) { "${LibrarySection.SERIES.name}-${it.seriesId}" }
        val current = entries.firstOrNull { it.entryId !in announced }
        val cards = alerts.mapNotNull { alert ->
            val entry = seriesEntry(alert.seriesId)
            val series = entry?.item ?: items[LibrarySection.SERIES]?.firstOrNull { it.id == alert.seriesId }
            series?.takeIf { allows(LibrarySection.SERIES, it) && (entry == null || entry.entryId != current?.entryId) }?.let { NewEpisodeCard(alert, it, entry) }
        }
        val shown = cards.mapTo(HashSet()) { "${LibrarySection.SERIES.name}-${it.alert.seriesId}" }
        return UpNext(current, cards, entries.filter { it.entryId != current?.entryId && it.entryId !in shown })
    }

    companion object {
        private val matureKeywords = listOf(
            "xxx", "adult", "18+", "porn", "erotic", "nsfw", "for adults", "onlyfans"
        )

        const val FAVOURITES = "favourites"
        const val RECENT = "recent"
        const val ALL = "all"
        const val LIST_PREFIX = "list:"

        /** For titles whose category the provider doesn't list, which would otherwise have no tile. */
        val UNCATEGORIZED = ProviderCategory("", "Uncategorized")

        fun byCategory(items: List<StreamItem>, categories: List<ProviderCategory>): Map<String, List<StreamItem>> {
            if (categories.isEmpty()) return emptyMap()
            val known = categories.mapTo(HashSet()) { it.id }
            return items.groupBy { item -> item.categoryId?.takeIf { it in known } ?: UNCATEGORIZED.id }
        }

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

/** Remembers the last result per section, because screens ask for the same list on every state change. */
private object HiddenCategoryFilter {
    private class Entry(val source: List<StreamItem>, val hidden: Set<String>, val result: List<StreamItem>)
    private val last = java.util.concurrent.ConcurrentHashMap<LibrarySection, Entry>()

    fun apply(section: LibrarySection, source: List<StreamItem>, hidden: Set<String>, categories: List<ProviderCategory>): List<StreamItem> {
        val prefix = "${section.name}-"
        val ids = if (hidden.isEmpty()) emptySet() else hidden.filter { it.startsWith(prefix) }.mapTo(HashSet()) { it.removePrefix(prefix) }
        if (ids.isEmpty()) return source
        last[section]?.let { if (it.source === source && it.hidden == hidden) return it.result }
        // Without a category list every title would count as uncategorized, and hiding those would empty the section.
        val known = if (OzOTVUiState.UNCATEGORIZED.id in ids && categories.isNotEmpty()) categories.mapTo(HashSet()) { it.id } else null
        return source.filter { it.categoryId !in ids && (known == null || it.categoryId in known) }.also { last[section] = Entry(source, hidden, it) }
    }
}
