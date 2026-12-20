package com.ozotv.byd.state

import android.app.Application
import android.app.UiModeManager
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.net.ConnectivityManager
import android.os.Build
import android.os.SystemClock
import android.util.Log
import com.ozotv.byd.data.BydGearReader
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.ozotv.byd.data.DemoCatalog
import com.ozotv.byd.data.LocalStore
import com.ozotv.byd.data.LowDataVariantMatcher
import com.ozotv.byd.data.PhonePairingServer
import com.ozotv.byd.data.XtreamClient
import com.ozotv.byd.data.XtreamUrlResolver
import com.ozotv.byd.model.AccountInfo
import com.ozotv.byd.model.AppSettings
import com.ozotv.byd.model.CachedLibrarySnapshot
import com.ozotv.byd.model.EpgProgram
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.LowDataMode
import com.ozotv.byd.model.MediaInfoDetails
import com.ozotv.byd.model.OzAccentTheme
import com.ozotv.byd.model.PlaybackRequest
import com.ozotv.byd.model.ProfileDataBundle
import com.ozotv.byd.model.ProviderCategory
import com.ozotv.byd.model.ProviderCatalogReconciler
import com.ozotv.byd.model.ProviderProfile
import com.ozotv.byd.model.ProviderSourceType
import com.ozotv.byd.model.ProviderSwitchSummary
import com.ozotv.byd.model.SavedItemEntry
import com.ozotv.byd.model.SeriesDetails
import com.ozotv.byd.model.StreamItem
import com.ozotv.byd.model.UserProfile
import com.ozotv.byd.model.VehicleGear
import com.ozotv.byd.model.VehiclePlaybackMode
import com.ozotv.byd.model.WatchHistoryEntry
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.isActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.UUID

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
    val providerSwitchSummary: ProviderSwitchSummary? = null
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

    companion object {
        private val matureKeywords = listOf(
            "xxx", "adult", "18+", "porn", "erotic", "nsfw", "for adults", "onlyfans"
        )

        fun isAdultOrMatureCategory(name: String): Boolean {
            val lower = name.lowercase()
            return matureKeywords.any { lower.contains(it) }
        }
    }
}

private data class CatalogIndexes(
    val visibleItems: Map<LibrarySection, List<StreamItem>>,
    val visibleCategories: Map<LibrarySection, List<ProviderCategory>>,
    val visibleItemsByCategory: Map<LibrarySection, Map<String, List<StreamItem>>>
)

class OzOTVViewModel(application: Application) : AndroidViewModel(application) {
    private val store = LocalStore(application)
    private val client = XtreamClient()
    private val _uiState = MutableStateFlow(OzOTVUiState())
    val uiState: StateFlow<OzOTVUiState> = _uiState.asStateFlow()

    private val _chargingTimerState = MutableStateFlow(ChargingTimerState())
    val chargingTimerState: StateFlow<ChargingTimerState> = _chargingTimerState.asStateFlow()

    private var libraryLoadJob: Job? = null
    private var playbackResolveJob: Job? = null
    private var chargingTimerJob: Job? = null
    private var pairingServer: PhonePairingServer? = null
    private var lastSavedProgressKey: String? = null
    private var lastSavedProgressPosMs: Long = -1L
    private var providerGeneration: Long = 0L
    private var parkVerifiedAtMs: Long? = null

    init {
        hydrateInitialState()
        if (_uiState.value.isCarHardware) monitorVehicleGear()
    }

    private fun hydrateInitialState() {
        val settings = store.loadSettings()
        val providers = store.loadProviders(settings.activeProviderId)
        val activeProvider = providers.firstOrNull { it.id == settings.activeProviderId } ?: providers.first()
        val profiles = store.loadUserProfiles()
        val activeProfile = profiles.firstOrNull { it.id == settings.activeProfileId } ?: profiles.first()
        // One-time migration for existing users: attach unscoped profile lists to the active provider without wiping preferences.
        store.migrateLegacyProfileDataIfNeeded(activeProvider.accountKey, profiles.map { it.id })
        val profileData = store.loadProfileData(activeProfile.id, activeProvider.accountKey)
        val metered = detectMeteredNetwork()
        val tvDevice = detectTvDevice()
        val carHardware = detectCarHardware()
        val carModeActive = settings.carModeEnabled ?: carHardware

        _uiState.value = OzOTVUiState(
            isTvDevice = tvDevice,
            isCarHardware = carHardware,
            parkedConfirmed = carHardware || !carModeActive,
            settings = settings.copy(activeProviderId = activeProvider.id, activeProfileId = activeProfile.id),
            providers = providers,
            activeProvider = activeProvider,
            profiles = profiles,
            activeProfile = activeProfile,
            profileData = profileData,
            watchHistoryByEntryId = profileData.watchHistory.associateBy { it.entryId },
            favouriteIds = profileData.favourites.mapTo(HashSet()) { it.entryId },
            watchLaterIds = profileData.watchLater.mapTo(HashSet()) { it.entryId },
            isNetworkMetered = metered
        )

        loadLibrary(activeProvider, forceRefresh = false)
    }

    private fun monitorVehicleGear() {
        viewModelScope.launch {
            val reader = withContext(Dispatchers.IO) { BydGearReader.open(getApplication<Application>()) } ?: return@launch
            var parkExpiry: Job? = null
            fun publish(gear: VehicleGear, sampledAtMs: Long? = null) {
                parkExpiry?.cancel()
                parkVerifiedAtMs = if (gear == VehicleGear.PARK) sampledAtMs else null
                _uiState.update { it.copy(vehicleGear = gear) }
                if (sampledAtMs != null && gear == VehicleGear.PARK) {
                    parkExpiry = launch {
                        delay((PARK_LEASE_MS - (SystemClock.elapsedRealtime() - sampledAtMs)).coerceAtLeast(0L))
                        parkVerifiedAtMs = null
                        _uiState.update { it.copy(vehicleGear = VehicleGear.UNKNOWN) }
                    }
                }
            }
            try {
                while (isActive) {
                    val (gear, sampledAtMs) = withContext(Dispatchers.IO) {
                        val now = SystemClock.elapsedRealtime()
                        reader.read() to now
                    }
                    if (SystemClock.elapsedRealtime() - sampledAtMs < PARK_LEASE_MS) {
                        publish(gear, sampledAtMs)
                    } else {
                        publish(VehicleGear.UNKNOWN)
                    }
                    delay(250)
                }
            } catch (error: ReflectiveOperationException) {
                Log.w("OzOTVGear", "Lost BYD gear readings: ${error.javaClass.simpleName}")
            } catch (error: SecurityException) {
                Log.w("OzOTVGear", "BYD no longer allows gear readings")
            } finally {
                publish(VehicleGear.UNKNOWN)
            }
        }
    }

    fun canShowVideoNow(): Boolean {
        val state = _uiState.value
        return state.vehiclePlaybackMode == VehiclePlaybackMode.VIDEO &&
            (!state.isCarHardware || parkVerifiedAtMs?.let { SystemClock.elapsedRealtime() - it < PARK_LEASE_MS } == true)
    }

    fun confirmParked() {
        _uiState.update { it.copy(parkedConfirmed = true, drivingAudioOnlyMode = false) }
    }

    fun setDrivingAudioOnlyMode(enabled: Boolean) {
        _uiState.update { it.copy(drivingAudioOnlyMode = enabled) }
    }

    fun toggleDrivingAudioOnlyMode() {
        _uiState.update { it.copy(drivingAudioOnlyMode = !it.drivingAudioOnlyMode) }
    }

    fun selectTab(tab: NavTab) {
        _uiState.update {
            it.copy(
                activeTab = tab,
                selectedMovie = null,
                selectedSeries = null
            )
        }
    }

    fun refreshNetworkState() {
        val metered = detectMeteredNetwork()
        if (_uiState.value.isNetworkMetered != metered) {
            _uiState.update { it.copy(isNetworkMetered = metered) }
        }
    }

    // --- Charging Stop Timer (isolated flow) ---

    fun startChargingTimer(minutes: Int) {
        chargingTimerJob?.cancel()
        val totalSec = (minutes.coerceIn(1, 240)) * 60L
        _chargingTimerState.value = ChargingTimerState(
            remainingSec = totalSec,
            totalSec = totalSec,
            completed = false
        )
        chargingTimerJob = viewModelScope.launch {
            var remaining = totalSec
            while (remaining > 0L) {
                delay(1000L)
                remaining -= 1L
                _chargingTimerState.update { it.copy(remainingSec = remaining) }
            }
            _chargingTimerState.update { it.copy(remainingSec = 0L, completed = true) }
        }
    }

    fun extendChargingTimer(extraMinutes: Int = 5) {
        val current = _chargingTimerState.value.remainingSec ?: 0L
        val nextMinutes = ((current / 60L) + extraMinutes).toInt().coerceAtLeast(1)
        startChargingTimer(nextMinutes)
    }

    fun cancelChargingTimer() {
        chargingTimerJob?.cancel()
        _chargingTimerState.value = ChargingTimerState()
    }

    // --- Providers & Library Loading ---

    private suspend fun buildCatalogIndexes(
        items: Map<LibrarySection, List<StreamItem>>,
        categories: Map<LibrarySection, List<ProviderCategory>>,
        isKids: Boolean
    ): CatalogIndexes = withContext(Dispatchers.Default) {
        val visCats = HashMap<LibrarySection, List<ProviderCategory>>(3)
        val visItems = HashMap<LibrarySection, List<StreamItem>>(3)
        val byCat = HashMap<LibrarySection, Map<String, List<StreamItem>>>(3)

        for (section in LibrarySection.entries) {
            val rawCats = categories[section].orEmpty()
            val filteredCats = if (!isKids) rawCats else rawCats.filterNot { OzOTVUiState.isAdultOrMatureCategory(it.name) }
            val allowedCatIds = if (isKids) filteredCats.mapTo(HashSet()) { it.id } else emptySet()

            val rawItems = items[section].orEmpty()
            val filteredItems = if (!isKids) {
                rawItems
            } else {
                rawItems.filter { item ->
                    val catOk = item.categoryId == null || allowedCatIds.isEmpty() || item.categoryId in allowedCatIds
                    catOk && !OzOTVUiState.isAdultOrMatureCategory(item.name)
                }
            }

            val grouped = HashMap<String, MutableList<StreamItem>>()
            for (item in filteredItems) {
                val cid = item.categoryId ?: continue
                grouped.getOrPut(cid) { ArrayList() }.add(item)
            }

            visCats[section] = filteredCats
            visItems[section] = filteredItems
            byCat[section] = grouped
        }
        CatalogIndexes(visItems, visCats, byCat)
    }

    fun loadLibrary(provider: ProviderProfile = _uiState.value.activeProvider, forceRefresh: Boolean = false) {
        if (_uiState.value.isSwitchingProvider) return
        val expectedGen = providerGeneration
        libraryLoadJob?.cancel()
        libraryLoadJob = viewModelScope.launch {
            _uiState.update {
                it.copy(
                    activeProvider = provider,
                    isLoading = true,
                    errorMessage = null,
                    statusMessage = "Loading ${provider.name}..."
                )
            }

            // 1. Instant disk cache hydration for fast BYD head-unit boot
            if (!forceRefresh && provider.sourceType != ProviderSourceType.DEMO) {
                val cached = withContext(Dispatchers.IO) { store.loadCachedLibrary(provider.accountKey) }
                if (cached != null) {
                    val age = System.currentTimeMillis() - cached.savedAtMs
                    val cachedItems = mapOf(
                        LibrarySection.LIVE to cached.live,
                        LibrarySection.MOVIES to cached.movies,
                        LibrarySection.SERIES to cached.series
                    )
                    val cachedCats = mapOf(
                        LibrarySection.LIVE to cached.liveCategories,
                        LibrarySection.MOVIES to cached.movieCategories,
                        LibrarySection.SERIES to cached.seriesCategories
                    )
                    val cacheProfile = _uiState.value.activeProfile
                    val indexes = buildCatalogIndexes(cachedItems, cachedCats, cacheProfile.isKids)
                    if (providerGeneration != expectedGen) return@launch
                    val finalIndexes = if (_uiState.value.activeProfile.isKids != cacheProfile.isKids) {
                        buildCatalogIndexes(cachedItems, cachedCats, _uiState.value.activeProfile.isKids)
                    } else indexes
                    if (providerGeneration != expectedGen) return@launch
                    val total = cached.live.size + cached.movies.size + cached.series.size
                    _uiState.update {
                        it.copy(
                            items = cachedItems,
                            categories = cachedCats,
                            visibleItems = finalIndexes.visibleItems,
                            visibleCategories = finalIndexes.visibleCategories,
                            visibleItemsByCategory = finalIndexes.visibleItemsByCategory,
                            lastSyncedAtMs = cached.savedAtMs,
                            statusMessage = "Loaded $total cached titles"
                        )
                    }
                    if (total > 0 && age < LocalStore.CACHE_MAX_AGE_MS) {
                        _uiState.update { it.copy(isLoading = false) }
                        return@launch
                    }
                }
            }

            // 2. Network / Demo fetch
            try {
                val payload = client.loadLibrary(provider)
                if (providerGeneration != expectedGen) return@launch
                val now = System.currentTimeMillis()
                val total = payload.items.values.sumOf { it.size }
                if (total > 0 && provider.sourceType != ProviderSourceType.DEMO) {
                    withContext(Dispatchers.IO) {
                        store.saveCachedLibrary(
                            CachedLibrarySnapshot(
                                accountKey = provider.accountKey,
                                savedAtMs = now,
                                live = payload.items[LibrarySection.LIVE].orEmpty(),
                                movies = payload.items[LibrarySection.MOVIES].orEmpty(),
                                series = payload.items[LibrarySection.SERIES].orEmpty(),
                                liveCategories = payload.categories[LibrarySection.LIVE].orEmpty(),
                                movieCategories = payload.categories[LibrarySection.MOVIES].orEmpty(),
                                seriesCategories = payload.categories[LibrarySection.SERIES].orEmpty()
                            )
                        )
                    }
                }
                if (providerGeneration != expectedGen) return@launch
                var publishProfile = _uiState.value.activeProfile
                var currentBundle = withContext(Dispatchers.IO) { store.loadProfileData(publishProfile.id, provider.accountKey) }
                var reconciled = withContext(Dispatchers.Default) {
                    ProviderCatalogReconciler.reconcileBundle(currentBundle, payload.items)
                }
                var indexes = buildCatalogIndexes(payload.items, payload.categories, publishProfile.isKids)
                // Re-check if user switched profiles while building indexes
                if (_uiState.value.activeProfile.id != publishProfile.id) {
                    publishProfile = _uiState.value.activeProfile
                    currentBundle = withContext(Dispatchers.IO) { store.loadProfileData(publishProfile.id, provider.accountKey) }
                    reconciled = withContext(Dispatchers.Default) {
                        ProviderCatalogReconciler.reconcileBundle(currentBundle, payload.items)
                    }
                    indexes = buildCatalogIndexes(payload.items, payload.categories, publishProfile.isKids)
                }
                if (providerGeneration != expectedGen) return@launch
                if (reconciled.prunedCount > 0 || reconciled.bundle != currentBundle) {
                    withContext(Dispatchers.IO + NonCancellable) {
                        store.saveProfileData(publishProfile.id, provider.accountKey, reconciled.bundle)
                    }
                }
                _uiState.update {
                    it.copy(
                        items = payload.items,
                        categories = payload.categories,
                        visibleItems = indexes.visibleItems,
                        visibleCategories = indexes.visibleCategories,
                        visibleItemsByCategory = indexes.visibleItemsByCategory,
                        profileData = reconciled.bundle,
                        watchHistoryByEntryId = reconciled.bundle.watchHistory.associateBy { h -> h.entryId },
                        favouriteIds = reconciled.bundle.favourites.mapTo(HashSet()) { f -> f.entryId },
                        watchLaterIds = reconciled.bundle.watchLater.mapTo(HashSet()) { w -> w.entryId },
                        accountInfo = payload.accountInfo,
                        isLoading = false,
                        errorMessage = null,
                        lastSyncedAtMs = now,
                        statusMessage = if (total > 0) "Connected · $total titles ready" else "Connected · no titles returned"
                    )
                }
            } catch (ce: CancellationException) {
                throw ce
            } catch (t: Throwable) {
                if (providerGeneration != expectedGen) return@launch
                _uiState.update {
                    it.copy(
                        isLoading = false,
                        errorMessage = t.message ?: "Failed to connect to provider",
                        statusMessage = null
                    )
                }
            }
        }
    }

    fun dismissProviderSwitchSummary() {
        _uiState.update { it.copy(providerSwitchSummary = null) }
    }

    /**
     * Transactional provider switch: stages & verifies the target provider's catalog (or its per-provider cache when offline)
     * BEFORE mutating activeProvider, settings, catalog, or profileData. On failure or cancellation, rolls back cleanly.
     */
    private fun performTransactionalProviderSwitch(
        target: ProviderProfile,
        forceRefresh: Boolean,
        pendingProviderList: List<ProviderProfile>? = null,
        showNotice: Boolean = true,
        skipParkingPrevious: Boolean = false,
        fallbackToDemoOnError: Boolean = false,
        onProviderSave: ((String?) -> Unit)? = null,
        onCommittedIO: (() -> Unit)? = null
    ) {
        val previous = _uiState.value.activeProvider
        val isSameProvider = previous.accountKey == target.accountKey

        if (isSameProvider && onProviderSave == null) {
            if (pendingProviderList != null) {
                store.saveProviders(pendingProviderList)
            }
            val updatedSettings = _uiState.value.settings.copy(activeProviderId = target.id)
            store.saveSettings(updatedSettings)
            _uiState.update {
                it.copy(
                    providers = pendingProviderList ?: it.providers,
                    settings = updatedSettings,
                    activeProvider = target
                )
            }
            loadLibrary(target, forceRefresh = forceRefresh)
            return
        }

        libraryLoadJob?.cancel()
        libraryLoadJob = viewModelScope.launch {
            _uiState.update {
                it.copy(
                    isLoading = true,
                    isSwitchingProvider = true,
                    errorMessage = null,
                    statusMessage = "Switching to ${target.name}..."
                )
            }

            try {
                // Stage ALL network I/O, disk cache writes, reconciliation, and index building BEFORE persisting any active state.
                var fromCache = false
                var savedAtMs = System.currentTimeMillis()
                var effectiveTarget = target
                val stagedPayload = try {
                    if (!forceRefresh && target.sourceType != ProviderSourceType.DEMO) {
                        val cached = withContext(Dispatchers.IO) { store.loadCachedLibrary(target.accountKey) }
                        if (cached != null) {
                            val totalCached = cached.live.size + cached.movies.size + cached.series.size
                            val age = System.currentTimeMillis() - cached.savedAtMs
                            if (totalCached > 0 && age < LocalStore.CACHE_MAX_AGE_MS) {
                                fromCache = true
                                savedAtMs = cached.savedAtMs
                                com.ozotv.byd.data.LoadedLibraryPayload(
                                    items = mapOf(
                                        LibrarySection.LIVE to cached.live,
                                        LibrarySection.MOVIES to cached.movies,
                                        LibrarySection.SERIES to cached.series
                                    ),
                                    categories = mapOf(
                                        LibrarySection.LIVE to cached.liveCategories,
                                        LibrarySection.MOVIES to cached.movieCategories,
                                        LibrarySection.SERIES to cached.seriesCategories
                                    ),
                                    accountInfo = null
                                )
                            } else {
                                client.loadLibrary(target)
                            }
                        } else {
                            client.loadLibrary(target)
                        }
                    } else {
                        client.loadLibrary(target)
                    }
                } catch (ce: CancellationException) {
                    throw ce
                } catch (networkErr: Throwable) {
                    val cached = if (onProviderSave == null && target.sourceType != ProviderSourceType.DEMO) {
                        withContext(Dispatchers.IO) { store.loadCachedLibrary(target.accountKey) }
                    } else null
                    val totalCached = cached?.let { it.live.size + it.movies.size + it.series.size } ?: 0
                    if (cached != null && totalCached > 0) {
                        fromCache = true
                        savedAtMs = cached.savedAtMs
                        com.ozotv.byd.data.LoadedLibraryPayload(
                            items = mapOf(
                                LibrarySection.LIVE to cached.live,
                                LibrarySection.MOVIES to cached.movies,
                                LibrarySection.SERIES to cached.series
                            ),
                            categories = mapOf(
                                LibrarySection.LIVE to cached.liveCategories,
                                LibrarySection.MOVIES to cached.movieCategories,
                                LibrarySection.SERIES to cached.seriesCategories
                            ),
                            accountInfo = null
                        )
                    } else if (fallbackToDemoOnError) {
                        // When deleting the active provider and the replacement cannot connect, safely fall back to Demo so the deleted provider is never left active.
                        effectiveTarget = DemoCatalog.demoProvider
                        client.loadLibrary(DemoCatalog.demoProvider)
                    } else {
                        throw networkErr
                    }
                }

                // Write target's catalog cache file BEFORE the commit point (safe if cancelled; never touches active settings/profiles).
                val total = stagedPayload.items.values.sumOf { it.size }
                if (!fromCache && total > 0 && effectiveTarget.sourceType != ProviderSourceType.DEMO) {
                    withContext(Dispatchers.IO) {
                        store.saveCachedLibrary(
                            CachedLibrarySnapshot(
                                accountKey = effectiveTarget.accountKey,
                                savedAtMs = savedAtMs,
                                live = stagedPayload.items[LibrarySection.LIVE].orEmpty(),
                                movies = stagedPayload.items[LibrarySection.MOVIES].orEmpty(),
                                series = stagedPayload.items[LibrarySection.SERIES].orEmpty(),
                                liveCategories = stagedPayload.categories[LibrarySection.LIVE].orEmpty(),
                                movieCategories = stagedPayload.categories[LibrarySection.MOVIES].orEmpty(),
                                seriesCategories = stagedPayload.categories[LibrarySection.SERIES].orEmpty()
                            )
                        )
                    }
                }

                // Stage reconciliation in memory without mutating disk yet.
                val allProfilesSnapshot = _uiState.value.profiles
                val reconciledByProfileId = withContext(Dispatchers.IO) {
                    allProfilesSnapshot.associate { prof ->
                        val loaded = store.loadProfileData(prof.id, effectiveTarget.accountKey)
                        prof.id to ProviderCatalogReconciler.reconcileBundle(loaded, stagedPayload.items)
                    }
                }

                var commitProfile = _uiState.value.activeProfile
                var indexes = buildCatalogIndexes(stagedPayload.items, stagedPayload.categories, commitProfile.isKids)
                if (_uiState.value.activeProfile.id != commitProfile.id) {
                    commitProfile = _uiState.value.activeProfile
                    indexes = buildCatalogIndexes(stagedPayload.items, stagedPayload.categories, commitProfile.isKids)
                }

                // Final cancellation check right before atomic commit: nothing active has been mutated on disk yet!
                ensureActive()

                val latestState = _uiState.value
                val finalActiveProfile = latestState.activeProfile
                val activeReconciled = reconciledByProfileId[finalActiveProfile.id]
                    ?: ProviderCatalogReconciler.ReconciledBundle(ProfileDataBundle(), 0)
                val clearedEpgCount = latestState.shortEpgByStreamId.size
                val finalProviders = if (pendingProviderList != null) {
                    if (effectiveTarget.id == DemoCatalog.demoProvider.id && pendingProviderList.none { it.id == effectiveTarget.id }) {
                        pendingProviderList + DemoCatalog.demoProvider
                    } else pendingProviderList
                } else latestState.providers
                val updatedSettings = latestState.settings.copy(
                    activeProviderId = effectiveTarget.id,
                    activeProfileId = finalActiveProfile.id
                )

                // Non-cancellable atomic commit of disk state + generation bump + UI state publication
                withContext(NonCancellable) {
                    withContext(Dispatchers.IO) {
                        if (!skipParkingPrevious) {
                            store.saveProfileData(finalActiveProfile.id, previous.accountKey, latestState.profileData)
                        }
                        for ((profId, rec) in reconciledByProfileId) {
                            store.saveProfileData(profId, effectiveTarget.accountKey, rec.bundle)
                        }
                        if (pendingProviderList != null) {
                            store.saveProviders(finalProviders)
                        }
                        store.saveSettings(updatedSettings)
                        onCommittedIO?.invoke()
                    }

                    providerGeneration += 1L
                    playbackResolveJob?.cancel()

                    // Re-verify active profile right after disk I/O so switching into Kids mode mid-write never publishes adult indexes or lists.
                    val publishProfile = _uiState.value.activeProfile
                    val publishReconciled = if (publishProfile.id == finalActiveProfile.id) {
                        activeReconciled
                    } else {
                        reconciledByProfileId[publishProfile.id] ?: withContext(Dispatchers.IO) {
                            ProviderCatalogReconciler.reconcileBundle(
                                store.loadProfileData(publishProfile.id, effectiveTarget.accountKey),
                                stagedPayload.items
                            )
                        }
                    }
                    val publishIndexes = if (publishProfile.isKids == commitProfile.isKids) {
                        indexes
                    } else {
                        buildCatalogIndexes(stagedPayload.items, stagedPayload.categories, publishProfile.isKids)
                    }
                    val publishSettings = if (publishProfile.id == updatedSettings.activeProfileId) {
                        updatedSettings
                    } else {
                        val synced = updatedSettings.copy(activeProfileId = publishProfile.id)
                        withContext(Dispatchers.IO) { store.saveSettings(synced) }
                        synced
                    }

                    val summary = if (showNotice && !isSameProvider) {
                        ProviderSwitchSummary(
                            targetProviderName = effectiveTarget.name,
                            restoredFavouritesCount = publishReconciled.bundle.favourites.size,
                            restoredWatchLaterCount = publishReconciled.bundle.watchLater.size,
                            restoredHistoryCount = publishReconciled.bundle.watchHistory.size,
                            prunedUnavailableCount = publishReconciled.prunedCount,
                            clearedEpgCount = clearedEpgCount
                        )
                    } else null

                    _uiState.update {
                        it.copy(
                            providers = finalProviders,
                            settings = publishSettings,
                            activeProvider = effectiveTarget,
                            items = stagedPayload.items,
                            categories = stagedPayload.categories,
                            visibleItems = publishIndexes.visibleItems,
                            visibleCategories = publishIndexes.visibleCategories,
                            visibleItemsByCategory = publishIndexes.visibleItemsByCategory,
                            profileData = publishReconciled.bundle,
                            watchHistoryByEntryId = publishReconciled.bundle.watchHistory.associateBy { h -> h.entryId },
                            favouriteIds = publishReconciled.bundle.favourites.mapTo(HashSet()) { f -> f.entryId },
                            watchLaterIds = publishReconciled.bundle.watchLater.mapTo(HashSet()) { w -> w.entryId },
                            accountInfo = stagedPayload.accountInfo,
                            selectedMovie = null,
                            selectedMovieDetails = null,
                            selectedSeries = null,
                            selectedSeriesDetails = null,
                            activePlayback = null,
                            shortEpgByStreamId = emptyMap(),
                            isLoading = false,
                            isSwitchingProvider = false,
                            errorMessage = null,
                            lastSyncedAtMs = savedAtMs,
                            statusMessage = if (fromCache) "Offline · loaded $total cached titles" else if (total > 0) "Connected · $total titles ready" else "Connected · no titles returned",
                            providerSwitchSummary = summary
                        )
                    }
                    onProviderSave?.invoke(null)
                }
            } catch (ce: CancellationException) {
                _uiState.update { it.copy(isLoading = false, isSwitchingProvider = false) }
                onProviderSave?.invoke("Connecting was cancelled. Your changes were not saved.")
                throw ce
            } catch (t: Throwable) {
                val message = if (onProviderSave != null) {
                    "Could not connect. Check the address, sign-in details, and internet connection. No changes were saved."
                } else {
                    "Could not switch to ${target.name}: ${t.message ?: "connection failed"}. Kept ${previous.name}."
                }
                _uiState.update {
                    it.copy(
                        isLoading = false,
                        isSwitchingProvider = false,
                        errorMessage = message,
                        statusMessage = null
                    )
                }
                onProviderSave?.invoke(message)
            }
        }
    }

    fun selectProvider(provider: ProviderProfile) {
        performTransactionalProviderSwitch(
            target = provider,
            forceRefresh = false,
            pendingProviderList = null,
            showNotice = true
        )
    }

    fun saveProvider(profile: ProviderProfile, original: ProviderProfile?, onResult: (String?) -> Unit) {
        val current = _uiState.value
        val issue = ProviderProfile.saveError(profile, original, current.providers)
        if (issue != null || current.isSwitchingProvider) {
            onResult(issue ?: "Wait for the current connection to finish, then try again.")
            return
        }
        val saved = profile.copy(id = original?.id ?: UUID.randomUUID().toString())
        val updatedList = if (original == null) {
            listOf(saved) + current.providers
        } else {
            current.providers.map { if (it.id == original.id) saved else it }
        }
        if (original != null && (original.id != current.activeProvider.id || saved.hasSameConnection(original))) {
            store.saveProviders(updatedList)
            _uiState.update {
                it.copy(providers = updatedList, activeProvider = if (it.activeProvider.id == saved.id) saved else it.activeProvider)
            }
            onResult(null)
            return
        }
        performTransactionalProviderSwitch(
            target = saved,
            forceRefresh = true,
            pendingProviderList = updatedList,
            showNotice = true,
            onProviderSave = onResult
        )
    }

    fun removeProvider(provider: ProviderProfile) {
        if (provider.sourceType == ProviderSourceType.DEMO) return
        val wasActive = _uiState.value.activeProvider.id == provider.id
        val remaining = _uiState.value.providers.filterNot { it.id == provider.id }
            .ifEmpty { listOf(DemoCatalog.demoProvider) }
        val profileIds = _uiState.value.profiles.map { it.id }
        val purge: () -> Unit = {
            if (remaining.none { it.accountKey == provider.accountKey }) {
                store.purgeProviderData(provider.accountKey, profileIds)
            }
        }
        if (wasActive) {
            // Switch cleanly to replacement (or Demo fallback) WITHOUT parking the deleted provider, then purge deleted provider inside atomic commit.
            val nextActive = remaining.first()
            performTransactionalProviderSwitch(
                target = nextActive,
                forceRefresh = false,
                pendingProviderList = remaining,
                showNotice = true,
                skipParkingPrevious = true,
                fallbackToDemoOnError = true,
                onCommittedIO = purge
            )
        } else {
            store.saveProviders(remaining)
            viewModelScope.launch(Dispatchers.IO) { purge() }
            _uiState.update { it.copy(providers = remaining) }
        }
    }

    // --- Phone-to-BYD Wi-Fi QR Pairing ---

    fun startPhonePairing() {
        if (pairingServer != null) return
        viewModelScope.launch {
            val server = PhonePairingServer { received ->
                viewModelScope.launch(Dispatchers.Main) {
                    stopPhonePairing()
                    _uiState.update {
                        it.copy(pairedProvider = received, pairingStatus = "Details received. Review them before saving.")
                    }
                }
            }
            val url = withContext(Dispatchers.IO) { server.start() }
            if (url == null) {
                withContext(Dispatchers.IO) { server.stop() }
                _uiState.update {
                    it.copy(
                        pairingUrl = null,
                        pairingStatus = "Connect this device and your phone to the same Wi-Fi or hotspot to enable QR pairing"
                    )
                }
            } else {
                pairingServer = server
                _uiState.update {
                    it.copy(
                        pairingUrl = url,
                        pairingStatus = "Scan QR code or open $url on your phone (same Wi-Fi / hotspot)"
                    )
                }
            }
        }
    }

    fun clearPairedProvider() {
        _uiState.update { it.copy(pairedProvider = null, pairingStatus = null) }
    }

    fun stopPhonePairing() {
        val current = pairingServer
        pairingServer = null
        if (current != null) {
            viewModelScope.launch(Dispatchers.IO) { current.stop() }
        }
        _uiState.update { it.copy(pairingUrl = null, pairingStatus = null) }
    }

    // --- Profiles & Parental Controls ---

    fun switchProfile(profile: UserProfile, enteredPin: String? = null): Boolean {
        val current = _uiState.value.activeProfile
        if (current.isKids && !profile.isKids) {
            if (enteredPin != _uiState.value.settings.parentalPin) {
                return false
            }
        }
        val bundle = store.loadProfileData(profile.id, _uiState.value.activeProvider.accountKey)
        val updatedSettings = _uiState.value.settings.copy(activeProfileId = profile.id)
        store.saveSettings(updatedSettings)
        val rawItems = _uiState.value.items
        val rawCats = _uiState.value.categories
        _uiState.update {
            it.copy(
                activeProfile = profile,
                profileData = bundle,
                watchHistoryByEntryId = bundle.watchHistory.associateBy { h -> h.entryId },
                favouriteIds = bundle.favourites.mapTo(HashSet()) { f -> f.entryId },
                watchLaterIds = bundle.watchLater.mapTo(HashSet()) { w -> w.entryId },
                settings = updatedSettings,
                selectedMovie = null,
                selectedSeries = null
            )
        }
        val expectedGen = providerGeneration
        viewModelScope.launch {
            val indexes = buildCatalogIndexes(rawItems, rawCats, profile.isKids)
            _uiState.update {
                if (providerGeneration == expectedGen && it.activeProfile.id == profile.id) {
                    it.copy(
                        visibleItems = indexes.visibleItems,
                        visibleCategories = indexes.visibleCategories,
                        visibleItemsByCategory = indexes.visibleItemsByCategory
                    )
                } else it
            }
        }
        return true
    }

    fun addUserProfile(name: String, isKids: Boolean) {
        val trimmed = name.trim()
        if (trimmed.isEmpty()) return
        val palette = listOf(0xFF06B6D4L, 0xFF10B981L, 0xFFF59E0BL, 0xFFF43F5EL, 0xFF8B5CF6L)
        val color = palette[_uiState.value.profiles.size % palette.size]
        val newProfile = UserProfile(
            id = "profile-${UUID.randomUUID().toString().take(8)}",
            name = trimmed,
            isKids = isKids,
            avatarColorHex = color
        )
        val updated = _uiState.value.profiles + newProfile
        store.saveUserProfiles(updated)
        _uiState.update { it.copy(profiles = updated) }
    }

    // --- Details & EPG ---

    fun openMovieDetails(item: StreamItem) {
        val expectedGen = providerGeneration
        _uiState.update {
            it.copy(
                selectedMovie = item,
                selectedMovieDetails = null,
                isLoadingMovieDetails = true
            )
        }
        val provider = _uiState.value.activeProvider
        viewModelScope.launch {
            val details = runCatching { client.fetchMovieDetails(provider, item) }.getOrNull()
            _uiState.update {
                if (providerGeneration == expectedGen && it.selectedMovie?.id == item.id) {
                    it.copy(selectedMovieDetails = details, isLoadingMovieDetails = false)
                } else it
            }
        }
    }

    fun closeMovieDetails() {
        _uiState.update { it.copy(selectedMovie = null, selectedMovieDetails = null, isLoadingMovieDetails = false) }
    }

    fun openSeriesDetails(item: StreamItem) {
        val expectedGen = providerGeneration
        _uiState.update {
            it.copy(
                selectedSeries = item,
                selectedSeriesDetails = null,
                isLoadingSeriesDetails = true
            )
        }
        val provider = _uiState.value.activeProvider
        viewModelScope.launch {
            val details = runCatching { client.fetchSeriesDetails(provider, item) }.getOrNull()
            _uiState.update {
                if (providerGeneration == expectedGen && it.selectedSeries?.id == item.id) {
                    it.copy(selectedSeriesDetails = details, isLoadingSeriesDetails = false)
                } else it
            }
        }
    }

    fun closeSeriesDetails() {
        _uiState.update { it.copy(selectedSeries = null, selectedSeriesDetails = null, isLoadingSeriesDetails = false) }
    }

    fun fetchShortEpgIfNeeded(item: StreamItem) {
        val streamId = item.streamId ?: return
        if (_uiState.value.shortEpgByStreamId.containsKey(streamId)) return
        val provider = _uiState.value.activeProvider
        if (provider.sourceType != ProviderSourceType.XTREAM) return
        val expectedGen = providerGeneration
        viewModelScope.launch {
            val programs = runCatching { client.fetchShortEpg(provider, item) }.getOrDefault(emptyList())
            if (providerGeneration == expectedGen && programs.isNotEmpty()) {
                _uiState.update {
                    if (providerGeneration == expectedGen) {
                        it.copy(shortEpgByStreamId = it.shortEpgByStreamId + (streamId to programs))
                    } else it
                }
            }
        }
    }

    // --- Playback & Watch History ---

    fun startPlayback(
        section: LibrarySection,
        item: StreamItem,
        forceFullQuality: Boolean = false,
        seriesId: String? = null,
        seriesName: String? = null,
        seasonNumber: Int? = null,
        episodeQueue: List<StreamItem> = emptyList(),
        startFromBeginning: Boolean = false,
        overrideStartPositionMs: Long? = null
    ) {
        val expectedGen = providerGeneration
        playbackResolveJob?.cancel()
        playbackResolveJob = viewModelScope.launch {
            val state = _uiState.value
            val provider = state.activeProvider
            // Defense-in-depth: never let a stale/foreign provider item reach ExoPlayer/Media3.
            // Always resolve playback from the MATCHED live catalog item rather than the stale argument.
            val catalogLoaded = state.items.values.any { it.isNotEmpty() }
            if (!catalogLoaded) return@launch
            val lookup = ProviderCatalogReconciler.buildLookup(state.items)
            val verifiedItem: StreamItem = if (section == LibrarySection.SERIES && !seriesId.isNullOrBlank()) {
                val seriesExists = lookup.byId[LibrarySection.SERIES]?.containsKey(seriesId) == true
                if (!seriesExists) return@launch
                // Prefer verified episode from loaded SeriesDetails when available
                val fromDetails = state.selectedSeriesDetails
                    ?.takeIf { it.seriesId == seriesId }
                    ?.seasons?.asSequence()?.flatMap { it.episodes.asSequence() }
                    ?.firstOrNull { it.id == item.id }
                fromDetails ?: ProviderCatalogReconciler.findInCatalog(LibrarySection.SERIES, item, lookup)
                    ?: if (item.directSource.isNullOrBlank() && provider.sourceType == ProviderSourceType.XTREAM) item else return@launch
            } else {
                ProviderCatalogReconciler.findInCatalog(section, item, lookup) ?: return@launch
            }
            var chosenItem = verifiedItem
            var lowDataLabel: String? = null
            var usedSibling = false

            if (!forceFullQuality && state.isLowDataEffective && (section == LibrarySection.LIVE || section == LibrarySection.MOVIES)) {
                val pool = state.items[section].orEmpty()
                val match = withContext(Dispatchers.Default) {
                    LowDataVariantMatcher.preferredLowDataVariant(verifiedItem, pool)
                }
                if (providerGeneration != expectedGen) return@launch
                if (match != null) {
                    chosenItem = match.variant
                    lowDataLabel = "Low Data · ${match.qualityLabel}"
                    usedSibling = true
                } else {
                    lowDataLabel = "Low Data · 480p Cap"
                }
            }

            if (providerGeneration != expectedGen) return@launch
            val resolvedUrl = XtreamUrlResolver.resolvePlaybackUrl(chosenItem, section, provider) ?: return@launch
            val startMs = when {
                overrideStartPositionMs != null -> overrideStartPositionMs.coerceAtLeast(0L)
                section == LibrarySection.LIVE || startFromBeginning -> 0L
                else -> state.resumePositionMs(section, verifiedItem)
            }

            if (section == LibrarySection.LIVE) {
                fetchShortEpgIfNeeded(verifiedItem)
            }

            _uiState.update {
                if (providerGeneration != expectedGen) return@update it
                it.copy(
                    activePlayback = PlaybackRequest(
                        section = section,
                        item = verifiedItem,
                        resolvedUrl = resolvedUrl,
                        startPositionMs = startMs,
                        seriesId = seriesId,
                        seriesName = seriesName,
                        seasonNumber = seasonNumber,
                        episodeQueue = episodeQueue,
                        lowDataLabel = lowDataLabel,
                        usedLowDataSibling = usedSibling,
                        providerAccountKey = provider.accountKey,
                        profileId = state.activeProfile.id,
                        liveHlsFallbackUrl = if (section == LibrarySection.LIVE) {
                            XtreamUrlResolver.resolveXtreamLiveHlsFallback(chosenItem, provider)
                        } else null
                    )
                )
            }
        }
    }

    fun closePlayback() {
        playbackResolveJob?.cancel()
        _uiState.update { it.copy(activePlayback = null) }
    }

    fun recordPlaybackProgress(
        request: PlaybackRequest,
        positionMs: Long,
        durationMs: Long,
        forcePersist: Boolean = false
    ) {
        if (request.section == LibrarySection.LIVE && positionMs < 3_000L) return
        if (request.section != LibrarySection.LIVE && positionMs < 5_000L) return
        val currentState = _uiState.value
        // Ignore late disposal saves if the user has already switched providers or profiles
        if (request.providerAccountKey.isNotEmpty() && request.providerAccountKey != currentState.activeProvider.accountKey) return
        if (request.profileId.isNotEmpty() && request.profileId != currentState.activeProfile.id) return
        val entryId = request.item.entryId(request.section)
        if (!forcePersist && entryId == lastSavedProgressKey && kotlin.math.abs(positionMs - lastSavedProgressPosMs) < 5_000L) {
            return
        }
        lastSavedProgressKey = entryId
        lastSavedProgressPosMs = positionMs

        val newEntry = WatchHistoryEntry(
            entryId = entryId,
            section = request.section,
            item = request.item,
            positionMs = positionMs.coerceAtLeast(0L),
            durationMs = durationMs.coerceAtLeast(0L),
            updatedAtMs = System.currentTimeMillis(),
            seriesId = request.seriesId,
            seriesName = request.seriesName,
            seasonNumber = request.seasonNumber
        )
        val profileId = _uiState.value.activeProfile.id
        val providerAccountKey = _uiState.value.activeProvider.accountKey
        val currentData = _uiState.value.profileData
        val updatedHistory = (listOf(newEntry) + currentData.watchHistory.filterNot { it.entryId == entryId }).take(40)
        val updatedBundle = currentData.copy(watchHistory = updatedHistory)
        _uiState.update {
            it.copy(
                profileData = updatedBundle,
                watchHistoryByEntryId = updatedHistory.associateBy { h -> h.entryId }
            )
        }
        viewModelScope.launch(Dispatchers.IO) { store.saveProfileData(profileId, providerAccountKey, updatedBundle) }
    }

    fun toggleFavourite(section: LibrarySection, item: StreamItem) {
        val entryId = item.entryId(section)
        val profileId = _uiState.value.activeProfile.id
        val providerAccountKey = _uiState.value.activeProvider.accountKey
        val currentData = _uiState.value.profileData
        val exists = entryId in _uiState.value.favouriteIds
        val updatedFavs = if (exists) {
            currentData.favourites.filterNot { it.entryId == entryId }
        } else {
            listOf(SavedItemEntry(entryId = entryId, section = section, item = item)) + currentData.favourites
        }
        val updatedBundle = currentData.copy(favourites = updatedFavs)
        _uiState.update {
            it.copy(
                profileData = updatedBundle,
                favouriteIds = updatedFavs.mapTo(HashSet()) { f -> f.entryId }
            )
        }
        viewModelScope.launch(Dispatchers.IO) { store.saveProfileData(profileId, providerAccountKey, updatedBundle) }
    }

    fun toggleWatchLater(section: LibrarySection, item: StreamItem) {
        val entryId = item.entryId(section)
        val profileId = _uiState.value.activeProfile.id
        val providerAccountKey = _uiState.value.activeProvider.accountKey
        val currentData = _uiState.value.profileData
        val exists = entryId in _uiState.value.watchLaterIds
        val updatedList = if (exists) {
            currentData.watchLater.filterNot { it.entryId == entryId }
        } else {
            listOf(SavedItemEntry(entryId = entryId, section = section, item = item)) + currentData.watchLater
        }
        val updatedBundle = currentData.copy(watchLater = updatedList)
        _uiState.update {
            it.copy(
                profileData = updatedBundle,
                watchLaterIds = updatedList.mapTo(HashSet()) { w -> w.entryId }
            )
        }
        viewModelScope.launch(Dispatchers.IO) { store.saveProfileData(profileId, providerAccountKey, updatedBundle) }
    }

    // --- Settings ---

    fun setTheme(theme: OzAccentTheme) = updateSettings { it.copy(theme = theme) }
    fun setLowDataMode(mode: LowDataMode) = updateSettings { it.copy(lowDataMode = mode) }
    fun setAutoPlayNextEpisode(enabled: Boolean) = updateSettings { it.copy(autoPlayNextEpisode = enabled) }
    fun setAutomaticDriveAudio(enabled: Boolean) = updateSettings { it.copy(automaticDriveAudio = enabled) }
    fun setCarModeEnabled(enabled: Boolean) {
        updateSettings { it.copy(carModeEnabled = enabled) }
        if (!enabled) {
            _uiState.update { it.copy(parkedConfirmed = true, drivingAudioOnlyMode = false) }
        }
    }
    fun setParentalPin(pin: String) {
        val clean = pin.filter(Char::isDigit).take(4)
        if (clean.length == 4) {
            updateSettings { it.copy(parentalPin = clean) }
        }
    }

    private fun updateSettings(transform: (AppSettings) -> AppSettings) {
        val updated = transform(_uiState.value.settings)
        store.saveSettings(updated)
        _uiState.update { it.copy(settings = updated) }
    }

    private fun detectMeteredNetwork(): Boolean {
        val cm = getApplication<Application>().getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
        return runCatching { cm?.isActiveNetworkMetered == true }.getOrDefault(false)
    }

    private fun detectTvDevice(): Boolean {
        val app = getApplication<Application>()
        val uiModeMgr = app.getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
        val isTvUi = uiModeMgr?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION
        val hasLeanback = app.packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK)
        return isTvUi || hasLeanback
    }

    private fun detectCarHardware(): Boolean {
        val app = getApplication<Application>()
        val uiModeMgr = app.getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
        if (uiModeMgr?.currentModeType == Configuration.UI_MODE_TYPE_CAR) return true
        if (app.packageManager.hasSystemFeature(PackageManager.FEATURE_AUTOMOTIVE)) return true
        val fingerprint = "${Build.MANUFACTURER} ${Build.BRAND} ${Build.MODEL} ${Build.PRODUCT}".lowercase()
        return fingerprint.contains("byd") || fingerprint.contains("dilink")
    }

    override fun onCleared() {
        super.onCleared()
        chargingTimerJob?.cancel()
        stopPhonePairing()
    }

    private companion object {
        const val PARK_LEASE_MS = 750L
    }
}
