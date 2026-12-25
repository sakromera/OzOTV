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
import com.ozotv.byd.data.AssistGearReader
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
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.LowDataMode
import com.ozotv.byd.model.MediaInfoDetails
import com.ozotv.byd.model.OzAccentTheme
import com.ozotv.byd.model.PlaybackRequest
import com.ozotv.byd.model.ProfileDataBundle
import com.ozotv.byd.model.ProviderCategory
import com.ozotv.byd.model.ProviderCatalogReconciler
import com.ozotv.byd.model.ProviderCatalogReconciler.CatalogLookup
import com.ozotv.byd.model.ProviderProfile
import com.ozotv.byd.model.SyncMemory
import com.ozotv.byd.l10n.L10n
import android.net.Network
import android.net.NetworkCapabilities
import android.net.Uri
import com.ozotv.byd.guide.CatchUp
import com.ozotv.byd.guide.GuideState
import com.ozotv.byd.guide.ProgramReminder
import com.ozotv.byd.guide.Reminders
import com.ozotv.byd.guide.TvGuide
import com.ozotv.byd.model.ChannelList
import com.ozotv.byd.model.EpgProgram
import com.ozotv.byd.data.SubtitleResult
import com.ozotv.byd.data.SubtitleSearch
import com.ozotv.byd.data.Trakt
import com.ozotv.byd.data.TraktConfig
import com.ozotv.byd.discover.Titles
import com.ozotv.byd.data.DownloadEntry
import com.ozotv.byd.discover.Discover
import com.ozotv.byd.discover.DiscoverPick
import com.ozotv.byd.discover.DiscoverResult
import com.ozotv.byd.discover.TasteProfile
import com.ozotv.byd.discover.Vibe
import com.ozotv.byd.data.DownloadStatus
import com.ozotv.byd.data.Downloads
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import com.ozotv.byd.sync.NearbySync
import com.ozotv.byd.sync.SyncAccount
import com.ozotv.byd.sync.SyncBundle
import com.ozotv.byd.sync.SyncState
import com.ozotv.byd.model.ProviderSourceType
import com.ozotv.byd.model.ProviderSwitchSummary
import com.ozotv.byd.model.SavedItemEntry
import com.ozotv.byd.model.SeriesDetails
import com.ozotv.byd.model.StreamItem
import com.ozotv.byd.model.UserProfile
import com.ozotv.byd.model.VehicleGear
import com.ozotv.byd.model.VehiclePlaybackMode
import com.ozotv.byd.model.WatchHistory
import com.ozotv.byd.model.WatchHistoryEntry
import com.ozotv.byd.model.NewEpisodeAlert
import com.ozotv.byd.model.NewEpisodes
import com.ozotv.byd.model.SeriesEpisodeCheck
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.isActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonObject
import java.util.UUID

private data class CatalogIndexes(
    val visibleItems: Map<LibrarySection, List<StreamItem>>,
    val visibleCategories: Map<LibrarySection, List<ProviderCategory>>,
    val visibleItemsByCategory: Map<LibrarySection, Map<String, List<StreamItem>>>
)

class OzOTVViewModel(application: Application) : AndroidViewModel(application) {
    private val store = LocalStore(application)
    @OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)
    private val profileSaveDispatcher = Dispatchers.IO.limitedParallelism(1)
    private val client = XtreamClient()
    private val _uiState = MutableStateFlow(OzOTVUiState())
    val uiState: StateFlow<OzOTVUiState> = _uiState.asStateFlow()

    private val _chargingTimerState = MutableStateFlow(ChargingTimerState())
    val chargingTimerState: StateFlow<ChargingTimerState> = _chargingTimerState.asStateFlow()

    // All of the following are only read/written on the Main thread.
    private var libraryLoadJob: Job? = null
    private var playbackResolveJob: Job? = null
    private var profileSwitchJob: Job? = null
    private var chargingTimerJob: Job? = null
    private var pairingStartJob: Job? = null
    private var pairingServer: PhonePairingServer? = null
    private var lastSavedProgressKey: String? = null
    private var lastSavedProgressPosMs: Long = -1L
    /** Bumped whenever a different provider's data is committed; async work must match it before publishing. */
    private var providerRevision: Long = 0L
    /** Bumped whenever the active profile (and its lists/indexes) is published. */
    private var profileRevision: Long = 0L
    /** Bumped on every in-memory edit of the active profile's lists (history, favourites, watch later). */
    private var profileDataRevision: Long = 0L
    /** Bumped whenever `items`/`categories` are published; keys the cached [CatalogLookup]. */
    private var catalogRevision: Long = 0L
    private var catalogLookupRevision: Long = -1L
    private var catalogLookupDeferred: Deferred<CatalogLookup>? = null
    private var parkVerifiedAtMs: Long? = null
    private var episodeScanJob: Job? = null
    private val lastEpisodeScan = HashMap<String, Long>()
    private val nearbySync = NearbySync(application)
    private val downloads = Downloads(
        java.io.File(application.filesDir, "downloads"), XtreamClient.sharedHttpClient, XtreamClient.USER_AGENT,
        CoroutineScope(viewModelScope.coroutineContext + Dispatchers.Main),
        canStart = { !detectMeteredNetwork() || _uiState.value.settings.downloadOnMobileData }
    ) { entry ->
        _uiState.value.providers.firstOrNull { it.accountKey == entry.accountKey }
            ?.let { XtreamUrlResolver.resolvePlaybackUrl(entry.item, entry.section, it) }
    }
    private var syncMemory = SyncMemory()
    private var syncJob: Job? = null
    private var debouncedSyncJob: Job? = null
    /** Bumped on every settings or profile-list edit, so a sync never overwrites a change made while it was running. */
    private var sharedEditRevision = 0L

    init {
        val tvDevice = detectTvDevice()
        val carHardware = detectCarHardware()
        // Until storage is read, present a Kids-flagged placeholder so no adult/admin surface is exposed.
        _uiState.value = OzOTVUiState(
            isTvDevice = tvDevice,
            isCarHardware = carHardware,
            activeProfile = UserProfile(id = HYDRATING_PROFILE_ID, name = "", isKids = true),
            isLoading = true,
            statusMessage = "Loading…",
            isHydrated = false
        )
        viewModelScope.launch { hydrateInitialState() }
        if (carHardware) monitorVehicleGear()
    }

    private class HydratedStorage(
        val settings: AppSettings,
        val providers: List<ProviderProfile>,
        val activeProvider: ProviderProfile,
        val profiles: List<UserProfile>,
        val activeProfile: UserProfile,
        val profileData: ProfileDataBundle,
        val metered: Boolean,
        val syncMemory: SyncMemory,
        val reminders: List<ProgramReminder>,
        val trakt: TraktConfig
    )

    private val connectivity = application.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager

    /** The car can leave Wi-Fi with the app open, and downloads must notice before using mobile data. */
    private val networkCallback = object : ConnectivityManager.NetworkCallback() {
        private var hadInternet = false

        override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
            refreshNetworkState()
            val hasInternet = capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
            if (hasInternet && !hadInternet) viewModelScope.launch(Dispatchers.Main) { downloads.retryLostConnections() }
            hadInternet = hasInternet
        }

        override fun onLost(network: Network) {
            hadInternet = false
            refreshNetworkState()
        }
    }

    private fun observeDownloads() {
        runCatching { connectivity?.registerDefaultNetworkCallback(networkCallback) }
        viewModelScope.launch { downloads.entries.collect { entries -> _uiState.update { it.copy(downloads = entries) } } }
        viewModelScope.launch {
            // Many providers allow one connection, so downloads wait while something is streaming.
            _uiState.map { state ->
                state.isHydrated && !state.isSwitchingProvider && (state.activePlayback == null || state.activePlayback.isOffline) &&
                    (!state.isNetworkMetered || state.settings.downloadOnMobileData)
            }.distinctUntilChanged().collect(downloads::setAllowed)
        }
    }

    /** Reads JSON storage on IO so UI startup never blocks on disk, then publishes everything in one update. */
    private suspend fun hydrateInitialState() {
        val loaded = withContext(Dispatchers.IO) {
            val settings = store.loadSettings()
            val providers = store.loadProviders(settings.activeProviderId).ifEmpty { listOf(DemoCatalog.demoProvider) }
            val activeProvider = providers.firstOrNull { it.id == settings.activeProviderId } ?: providers.first()
            val profiles = store.loadUserProfiles().ifEmpty { LocalStore.defaultProfiles }
            val activeProfile = profiles.firstOrNull { it.id == settings.activeProfileId } ?: profiles.first()
            // One-time migration for existing users: attach unscoped profile lists to the active provider without wiping preferences.
            store.migrateLegacyProfileDataIfNeeded(activeProvider.accountKey, profiles.map { it.id })
            val profileData = ProviderCatalogReconciler.dedupeBundle(store.loadProfileData(activeProfile.id, activeProvider.accountKey))
            downloads.load()
            HydratedStorage(settings, providers, activeProvider, profiles, activeProfile, profileData, detectMeteredNetwork(), store.loadSyncMemory(), store.loadReminders(), store.loadTrakt())
        }
        syncMemory = loaded.syncMemory
        _trakt.value = loaded.trakt
        loaded.reminders.filter { it.startEpochSec > System.currentTimeMillis() / 1_000L }.forEach { Reminders.schedule(getApplication(), it) }
        val carHardware = _uiState.value.isCarHardware
        val carModeActive = loaded.settings.carModeEnabled ?: carHardware
        profileRevision += 1L
        _uiState.update {
            it.copy(
                parkedConfirmed = carHardware || !carModeActive,
                activeTab = startTabFor(loaded.settings.startScreen),
                settings = loaded.settings.copy(activeProviderId = loaded.activeProvider.id, activeProfileId = loaded.activeProfile.id),
                providers = loaded.providers,
                activeProvider = loaded.activeProvider,
                profiles = loaded.profiles,
                activeProfile = loaded.activeProfile,
                profileData = loaded.profileData,
                watchHistoryByEntryId = loaded.profileData.watchHistory.associateBy { h -> h.entryId },
                favouriteIds = loaded.profileData.favourites.mapTo(HashSet()) { f -> f.entryId },
                watchLaterIds = loaded.profileData.watchLater.mapTo(HashSet()) { w -> w.entryId },
                isNetworkMetered = loaded.metered,
                devicesSyncedAtMs = loaded.syncMemory.lastSyncedAtMs,
                devicesSyncedWith = loaded.syncMemory.lastPeerName,
                reminders = loaded.reminders,
                isHydrated = true
            )
        }
        observeDownloads()
        loadLibrary(loaded.activeProvider, forceRefresh = false)
        syncIfDue()
    }

    private val isHydrated: Boolean get() = _uiState.value.isHydrated

    private fun startTabFor(code: String): NavTab = when (code.lowercase()) {
        "live", "favourites", "lastchannel" -> NavTab.LIVE
        "movies" -> NavTab.MOVIES
        "series" -> NavTab.SERIES
        else -> NavTab.LOUNGE
    }

    /** Must be called on Main in the same frame that published [items] into `_uiState`. */
    private fun onCatalogPublished(items: Map<LibrarySection, List<StreamItem>>, prebuilt: CatalogLookup? = null) {
        catalogRevision += 1L
        catalogLookupRevision = catalogRevision
        catalogLookupDeferred = if (prebuilt != null) {
            CompletableDeferred(prebuilt)
        } else {
            viewModelScope.async(Dispatchers.Default) { ProviderCatalogReconciler.buildLookup(items) }
        }
        loadGuide()
        openPendingReminder()
    }

    /** Cached per catalog revision and built off Main, so channel zapping never rebuilds 50k-item maps. */
    private fun currentCatalogLookup(): Deferred<CatalogLookup> {
        val existing = catalogLookupDeferred
        if (existing != null && catalogLookupRevision == catalogRevision && !existing.isCancelled) return existing
        val items = _uiState.value.items
        val built = viewModelScope.async(Dispatchers.Default) { ProviderCatalogReconciler.buildLookup(items) }
        catalogLookupRevision = catalogRevision
        catalogLookupDeferred = built
        return built
    }

    private fun monitorVehicleGear() {
        viewModelScope.launch {
            var reader = withContext(Dispatchers.IO) { BydGearReader.open(getApplication<Application>()) }
            val assist = AssistGearReader(getApplication())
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
                    if (!isAppVisible && _uiState.value.activePlayback == null) {
                        if (_uiState.value.vehicleGear != VehicleGear.UNKNOWN) publish(VehicleGear.UNKNOWN)
                        delay(500)
                        continue
                    }
                    val (gear, sampledAtMs) = withContext(Dispatchers.IO) {
                        val now = SystemClock.elapsedRealtime()
                        val direct = try {
                            reader?.read()
                        } catch (error: ReflectiveOperationException) {
                            Log.w("OzOTVGear", "Lost BYD gear readings: ${error.javaClass.simpleName}")
                            reader = null
                            null
                        } catch (error: SecurityException) {
                            Log.w("OzOTVGear", "BYD no longer allows gear readings")
                            reader = null
                            null
                        }
                        // OzO Assist only fills in when the car itself didn't answer; it never overrules it.
                        (direct?.takeIf { it != VehicleGear.UNKNOWN } ?: assist.read(now)) to now
                    }
                    val isInTime = SystemClock.elapsedRealtime() - sampledAtMs < PARK_LEASE_MS
                    when {
                        isInTime && gear != VehicleGear.UNKNOWN -> publish(gear, sampledAtMs)
                        // One missed answer doesn't end Park early; without a new one it expires on its own.
                        parkVerifiedAtMs == null -> publish(VehicleGear.UNKNOWN)
                    }
                    delay(250)
                }
            } finally {
                publish(VehicleGear.UNKNOWN)
            }
        }
    }

    @Volatile private var isAppVisible = true

    fun setAppVisible(isVisible: Boolean) {
        isAppVisible = isVisible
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
                rawItems.filter { item -> OzOTVUiState.isKidsSafeItem(item, rawCats, allowedCatIds) }
            }

            val grouped = OzOTVUiState.byCategory(filteredItems, filteredCats)

            visCats[section] = if (OzOTVUiState.UNCATEGORIZED.id in grouped) filteredCats + OzOTVUiState.UNCATEGORIZED else filteredCats
            visItems[section] = filteredItems
            byCat[section] = grouped
        }
        CatalogIndexes(visItems, visCats, byCat)
    }

    fun loadLibrary(provider: ProviderProfile = _uiState.value.activeProvider, forceRefresh: Boolean = false) {
        if (!isHydrated || _uiState.value.isSwitchingProvider) return
        val expectedGen = providerRevision
        // In-memory lists belong to the provider that was active before this call.
        val inMemoryDataAccountKey = _uiState.value.activeProvider.accountKey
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
                    var profileRev = profileRevision
                    var finalIndexes = buildCatalogIndexes(cachedItems, cachedCats, _uiState.value.activeProfile.isKids)
                    while (providerRevision == expectedGen && profileRevision != profileRev) {
                        profileRev = profileRevision
                        finalIndexes = buildCatalogIndexes(cachedItems, cachedCats, _uiState.value.activeProfile.isKids)
                    }
                    if (providerRevision != expectedGen) return@launch
                    ensureActive()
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
                    playlistGuideUrl = cached.guideUrl
                    onCatalogPublished(cachedItems)
                    if (total > 0 && age < LocalStore.CACHE_MAX_AGE_MS && cached.hasCurrentIds(provider.sourceType)) {
                        _uiState.update { it.copy(isLoading = false) }
                        scanNewEpisodesIfNeeded()
                        return@launch
                    }
                }
            }

            // 2. Network / Demo fetch
            try {
                val payload = client.loadLibrary(provider)
                if (providerRevision != expectedGen) return@launch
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
                                seriesCategories = payload.categories[LibrarySection.SERIES].orEmpty(),
                                guideUrl = payload.embeddedEpgUrl,
                                idVersion = CachedLibrarySnapshot.ID_VERSION
                            )
                        )
                    }
                }
                if (providerRevision != expectedGen) return@launch
                val payloadLookup = withContext(Dispatchers.Default) { ProviderCatalogReconciler.buildLookup(payload.items) }
                // Re-run until the profile we reconciled for is still the published one, so a slow refresh can never
                // publish Profile A's lists or indexes under Profile B.
                while (true) {
                    val profileRev = profileRevision
                    val dataRev = profileDataRevision
                    val publishProfile = _uiState.value.activeProfile
                    // Reconcile from the live in-memory lists when they belong to this provider, so edits made while
                    // the refresh was in flight (e.g. Clear Watch History) are never resurrected from disk.
                    val currentBundle = if (provider.accountKey == inMemoryDataAccountKey) {
                        _uiState.value.profileData
                    } else {
                        withContext(Dispatchers.IO) { store.loadProfileData(publishProfile.id, provider.accountKey) }
                    }
                    val reconciled = withContext(Dispatchers.Default) {
                        ProviderCatalogReconciler.reconcileBundle(currentBundle, payload.items, payloadLookup)
                    }
                    val indexes = buildCatalogIndexes(payload.items, payload.categories, publishProfile.isKids)
                    if (providerRevision != expectedGen) return@launch
                    if (profileRevision != profileRev || profileDataRevision != dataRev) continue
                    if (reconciled.prunedCount > 0 || reconciled.bundle != currentBundle) {
                        withContext(profileSaveDispatcher + NonCancellable) {
                            store.saveProfileData(publishProfile.id, provider.accountKey, reconciled.bundle)
                        }
                    }
                    ensureActive()
                    if (providerRevision != expectedGen) return@launch
                    if (profileRevision != profileRev || profileDataRevision != dataRev) continue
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
                    playlistGuideUrl = payload.embeddedEpgUrl
                    onCatalogPublished(payload.items, payloadLookup)
                    scanNewEpisodesIfNeeded()
                    break
                }
            } catch (ce: CancellationException) {
                throw ce
            } catch (t: Throwable) {
                if (providerRevision != expectedGen) return@launch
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
                            if (totalCached > 0 && age < LocalStore.CACHE_MAX_AGE_MS && cached.hasCurrentIds(target.sourceType)) {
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
                                    embeddedEpgUrl = cached.guideUrl,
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
                            embeddedEpgUrl = cached.guideUrl,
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
                                seriesCategories = stagedPayload.categories[LibrarySection.SERIES].orEmpty(),
                                guideUrl = stagedPayload.embeddedEpgUrl,
                                idVersion = CachedLibrarySnapshot.ID_VERSION
                            )
                        )
                    }
                }

                // Stage reconciliation in memory without mutating disk yet.
                val allProfilesSnapshot = _uiState.value.profiles
                val stagedLookup = withContext(Dispatchers.Default) { ProviderCatalogReconciler.buildLookup(stagedPayload.items) }
                val reconciledByProfileId = withContext(Dispatchers.IO) {
                    allProfilesSnapshot.associate { prof ->
                        val loaded = store.loadProfileData(prof.id, effectiveTarget.accountKey)
                        prof.id to ProviderCatalogReconciler.reconcileBundle(loaded, stagedPayload.items, stagedLookup)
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
                    withContext(profileSaveDispatcher) {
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

                    providerRevision += 1L
                    playbackResolveJob?.cancel()

                    // Re-verify the active profile right before publishing (no suspension between the check and the update),
                    // so a profile switch during the commit never publishes another profile's lists or adult indexes.
                    var profileRev: Long
                    var publishProfile: UserProfile
                    var publishReconciled: ProviderCatalogReconciler.ReconciledBundle
                    var publishIndexes: CatalogIndexes
                    do {
                        profileRev = profileRevision
                        publishProfile = _uiState.value.activeProfile
                        val candidate = publishProfile
                        publishReconciled = if (candidate.id == finalActiveProfile.id) {
                            activeReconciled
                        } else {
                            reconciledByProfileId[candidate.id] ?: withContext(Dispatchers.IO) {
                                ProviderCatalogReconciler.reconcileBundle(
                                    store.loadProfileData(candidate.id, effectiveTarget.accountKey),
                                    stagedPayload.items,
                                    stagedLookup
                                )
                            }
                        }
                        publishIndexes = if (candidate.isKids == commitProfile.isKids) {
                            indexes
                        } else {
                            buildCatalogIndexes(stagedPayload.items, stagedPayload.categories, candidate.isKids)
                        }
                    } while (profileRevision != profileRev)
                    // Merge only the active ids into the LATEST settings so edits made during the switch (e.g. a PIN change) survive.
                    val publishSettings = _uiState.value.settings.copy(
                        activeProviderId = effectiveTarget.id,
                        activeProfileId = publishProfile.id
                    )
                    if (publishSettings != updatedSettings) store.saveSettings(publishSettings)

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
                    playlistGuideUrl = stagedPayload.embeddedEpgUrl
                    onCatalogPublished(stagedPayload.items, stagedLookup)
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
        if (!isHydrated) return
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
        if (issue != null || current.isSwitchingProvider || !current.isHydrated) {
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
        if (!isHydrated || provider.sourceType == ProviderSourceType.DEMO) return
        val wasActive = _uiState.value.activeProvider.id == provider.id
        val remaining = _uiState.value.providers.filterNot { it.id == provider.id }
            .ifEmpty { listOf(DemoCatalog.demoProvider) }
        val profileIds = _uiState.value.profiles.map { it.id }
        val purge: () -> Unit = {
            if (remaining.none { it.accountKey == provider.accountKey }) {
                store.purgeProviderData(provider.accountKey, profileIds)
                // Downloads may only be changed on the main thread, and this runs on another one.
                viewModelScope.launch(Dispatchers.Main) {
                    downloads.entries.value.filter { it.accountKey == provider.accountKey }.forEach { downloads.delete(it.id) }
                }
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
        if (pairingServer != null || pairingStartJob?.isActive == true) return
        lateinit var server: PhonePairingServer
        server = PhonePairingServer { received ->
            viewModelScope.launch(Dispatchers.Main) {
                if (pairingServer !== server) return@launch
                stopPhonePairing()
                _uiState.update {
                    it.copy(pairedProvider = received, pairingStatus = "Details received. Review them before saving.")
                }
            }
        }
        // Stored before suspending so stopPhonePairing()/onCleared() can always close it, even mid-startup.
        pairingServer = server
        pairingStartJob = viewModelScope.launch {
            val url = try {
                withContext(Dispatchers.IO) { server.start() }
            } catch (ce: CancellationException) {
                server.stop()
                throw ce
            }
            if (pairingServer !== server) {
                server.stop()
                return@launch
            }
            if (url == null) {
                pairingServer = null
                server.stop()
                _uiState.update {
                    it.copy(
                        pairingUrl = null,
                        pairingStatus = "Connect this device and your phone to the same Wi-Fi or hotspot to enable QR pairing"
                    )
                }
            } else {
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
        pairingStartJob?.cancel()
        pairingStartJob = null
        val current = pairingServer
        pairingServer = null
        // Synchronous and idempotent: closing the listening socket does not depend on viewModelScope being alive.
        current?.stop()
        _uiState.update { it.copy(pairingUrl = null, pairingStatus = null) }
    }

    // --- Profiles & Parental Controls ---

    /** True only for a real, user-chosen 4-digit PIN (blank or the placeholder "0000" never count). */
    fun hasCustomParentalPin(): Boolean = isCustomPin(_uiState.value.settings.parentalPin)

    /** Admin authorization: a blank/default PIN never authorizes. */
    fun verifyParentalPin(candidate: String): Boolean {
        val pin = _uiState.value.settings.parentalPin
        return isCustomPin(pin) && candidate == pin
    }

    /**
     * Sets, changes, or (with a blank [newPin]) clears the parental PIN. Requires [currentPin] when a custom PIN exists,
     * rejects the placeholder "0000", and is always rejected from an active Kids profile.
     */
    fun updateParentalPin(currentPin: String, newPin: String): Boolean {
        val state = _uiState.value
        if (!state.isHydrated || state.activeProfile.isKids) return false
        val existing = state.settings.parentalPin
        if (isCustomPin(existing) && currentPin != existing) return false
        val trimmed = newPin.trim()
        val next = when {
            trimmed.isEmpty() -> ""
            isCustomPin(trimmed) -> trimmed
            else -> return false
        }
        persistUserSettings(state.settings.copy(parentalPin = next))
        return true
    }

    private fun isCustomPin(pin: String): Boolean =
        pin.length == 4 && pin.all(Char::isDigit) && pin != AppSettings.DEFAULT_PARENTAL_PIN

    /** Leaving Kids keeps the legacy rule (entered == stored PIN, incl. the default) so nobody gets locked in; a cleared PIN allows it. */
    private fun canLeaveKids(enteredPin: String?): Boolean {
        val pin = _uiState.value.settings.parentalPin
        return pin.isEmpty() || enteredPin == pin
    }

    fun switchProfile(profile: UserProfile, enteredPin: String? = null): Boolean {
        if (!isHydrated) return false
        val current = _uiState.value.activeProfile
        if (current.isKids && !profile.isKids && !canLeaveKids(enteredPin)) {
            return false
        }
        if (profile.isKids) {
            playbackResolveJob?.cancel()
        }
        profileSwitchJob?.cancel()
        profileSwitchJob = viewModelScope.launch {
            // Profile, lists, and Kids-filtered indexes are published together in one update, and only if no provider,
            // catalog, or other profile publish happened while they were being built.
            while (true) {
                val providerRev = providerRevision
                val catalogRev = catalogRevision
                val profileRev = profileRevision
                val snapshot = _uiState.value
                val accountKey = snapshot.activeProvider.accountKey
                val bundle = withContext(Dispatchers.IO) {
                    ProviderCatalogReconciler.dedupeBundle(store.loadProfileData(profile.id, accountKey))
                }
                val indexes = buildCatalogIndexes(snapshot.items, snapshot.categories, profile.isKids)
                ensureActive()
                if (providerRevision != providerRev || catalogRevision != catalogRev || profileRevision != profileRev ||
                    _uiState.value.activeProvider.accountKey != accountKey
                ) continue
                profileRevision += 1L
                val updatedSettings = _uiState.value.settings.copy(activeProfileId = profile.id)
                _uiState.update {
                    it.copy(
                        activeProfile = profile,
                        profileData = bundle,
                        watchHistoryByEntryId = bundle.watchHistory.associateBy { h -> h.entryId },
                        favouriteIds = bundle.favourites.mapTo(HashSet()) { f -> f.entryId },
                        watchLaterIds = bundle.watchLater.mapTo(HashSet()) { w -> w.entryId },
                        visibleItems = indexes.visibleItems,
                        visibleCategories = indexes.visibleCategories,
                        visibleItemsByCategory = indexes.visibleItemsByCategory,
                        settings = updatedSettings,
                        selectedMovie = null,
                        selectedSeries = null,
                        activePlayback = if (profile.isKids) null else it.activePlayback
                    )
                }
                store.saveSettings(updatedSettings)
                break
            }
        }
        return true
    }

    fun addUserProfile(name: String, isKids: Boolean) {
        if (!isHydrated) return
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
        saveProfileList(_uiState.value.profiles + newProfile)
    }

    /** Removes a profile and its lists here and, at the next sync, on the user's other devices. */
    fun deleteUserProfile(profileId: String) {
        val state = _uiState.value
        if (!isHydrated || state.activeProfile.isKids || profileId == state.activeProfile.id || profileId == SyncBundle.MAIN_PROFILE) return
        syncMemory = syncMemory.copy(deletedProfiles = SyncBundle.recordingDeletion(syncMemory.deletedProfiles, profileId, System.currentTimeMillis()))
        saveProfileList(state.profiles.filterNot { it.id == profileId })
        state.providers.forEach { store.removeProfileData(profileId, it.accountKey) }
    }

    private fun saveProfileList(profiles: List<UserProfile>) {
        store.saveUserProfiles(profiles)
        _uiState.update { it.copy(profiles = profiles) }
        sharedEditRevision += 1L
        val now = System.currentTimeMillis()
        syncMemory = syncMemory.copy(
            profilesUpdatedAtMs = now, deletedProfiles = SyncBundle.refreshingDeletions(syncMemory.deletedProfiles, profiles, now)
        )
        store.saveSyncMemory(syncMemory)
        scheduleSync()
    }

    // --- Sync with iPhone and Apple TV ---

    fun syncIfDue() {
        if (System.currentTimeMillis() - syncMemory.lastSyncedAtMs >= SYNC_INTERVAL_MS) syncNow(isManual = false)
    }

    /** Waits for a pause in the user's changes, then shares them. */
    private fun scheduleSync() {
        if (!_uiState.value.settings.deviceSyncEnabled) return
        debouncedSyncJob?.cancel()
        debouncedSyncJob = viewModelScope.launch {
            delay(5_000L)
            syncNow(isManual = false)
        }
    }

    fun syncNow(isManual: Boolean = true) {
        val state = _uiState.value
        val provider = state.activeProvider
        val accounts = SyncBundle.accounts(provider)
        if (!state.isHydrated || syncJob?.isActive == true || accounts.isEmpty()) return
        if (!isManual && (!state.settings.deviceSyncEnabled || syncMemory.knownPeers.isEmpty())) return
        syncJob = viewModelScope.launch {
            _uiState.update { it.copy(isSyncingDevices = true, devicesSyncError = null) }
            try {
                val connected = HashSet<String>()
                val synced = nearbySync.findPeers().filter { peer -> exchange(peer, provider, accounts, isManual)?.let(connected::add) != null }.map { it.name }
                if (synced.isEmpty()) {
                    if (isManual) _uiState.update { it.copy(devicesSyncError = L10n.text("No iPhone or Apple TV with OzOTV open and the same provider was found on this Wi-Fi.", it.settings.appLanguage)) }
                    return@launch
                }
                syncMemory = syncMemory.copy(lastSyncedAtMs = System.currentTimeMillis(), lastPeerName = synced.joinToString(", "), knownPeers = syncMemory.knownPeers + connected)
                store.saveSyncMemory(syncMemory)
                _uiState.update { it.copy(devicesSyncedAtMs = syncMemory.lastSyncedAtMs, devicesSyncedWith = syncMemory.lastPeerName) }
            } finally {
                _uiState.update { it.copy(isSyncingDevices = false) }
            }
        }
    }

    /** Returns the other device's ID once both sides have everything. */
    private suspend fun exchange(peer: NearbySync.Peer, provider: ProviderProfile, accounts: List<SyncAccount>, isManual: Boolean): String? {
        val name = Build.MODEL ?: "Android"
        val (account, greeting) = accounts.firstNotNullOfOrNull { account ->
            nearbySync.exchange(peer, SyncBundle.greeting(account.key, syncMemory.deviceId, name, System.currentTimeMillis()), account.secret)?.let { account to it }
        } ?: return null
        val id = SyncBundle.deviceIdOf(greeting) ?: return null
        if (!isManual && id !in syncMemory.knownPeers) return null
        if (!applySyncReply(greeting, provider, account.key)) return null
        val merged = SyncBundle.encode(captureSyncState(provider), account.key, syncMemory.deviceId, name, System.currentTimeMillis())
        if (!_uiState.value.activeProvider.hasSameConnection(provider)) return null
        val reply = nearbySync.exchange(peer, merged, account.secret) ?: return null
        return id.takeIf { applySyncReply(reply, provider, account.key) }
    }

    private suspend fun captureSyncState(provider: ProviderProfile): SyncState {
        val state = _uiState.value
        val others = withContext(profileSaveDispatcher) {
            state.profiles.filter { it.id != state.activeProfile.id }.associate { it.id to store.loadProfileData(it.id, provider.accountKey) }
        }
        return SyncState(
            state.profiles, syncMemory.profilesUpdatedAtMs, others + (state.activeProfile.id to state.profileData),
            state.settings, syncMemory.settingsUpdatedAtMs, syncMemory.sharedSettings, syncMemory.deletedProfiles
        )
    }

    /** Merges into the data as it is now, not as it was when sent, and starts over if the user changes something meanwhile. */
    private suspend fun applySyncReply(reply: JsonObject, provider: ProviderProfile, key: String): Boolean {
        repeat(5) {
            val profileRev = profileRevision
            val dataRev = profileDataRevision
            val sharedRev = sharedEditRevision
            val current = captureSyncState(provider)
            val merged = withContext(Dispatchers.Default) { SyncBundle.merge(current, reply, key) } ?: return false
            val state = _uiState.value
            if (!state.activeProvider.hasSameConnection(provider)) return false
            if (profileRevision != profileRev || profileDataRevision != dataRev || sharedEditRevision != sharedRev) return@repeat
            val activeId = state.activeProfile.id
            // Another device may have deleted the profile in use; it stays here until the user switches away.
            val profiles = if (merged.profiles.any { it.id == activeId }) merged.profiles else merged.profiles + state.activeProfile
            syncMemory = syncMemory.copy(
                profilesUpdatedAtMs = merged.profilesUpdatedAtMs, settingsUpdatedAtMs = merged.settingsUpdatedAtMs,
                sharedSettings = merged.sharedSettings, deletedProfiles = merged.deletedProfiles
            )
            store.saveSyncMemory(syncMemory)
            store.saveUserProfiles(profiles)
            if (merged.settings != state.settings) persistSettings(merged.settings)
            _uiState.update { it.copy(profiles = profiles) }
            merged.profileData[activeId]?.let { data -> editProfileData(fromSync = true) { data } }
            withContext(profileSaveDispatcher) {
                merged.profileData.forEach { (id, data) ->
                    if (id != activeId && data != current.profileData[id]) store.saveProfileData(id, provider.accountKey, data)
                }
            }
            return true
        }
        return false
    }

    // --- Details & EPG ---

    fun openMovieDetails(item: StreamItem) {
        if (!_uiState.value.allows(LibrarySection.MOVIES, item)) return
        val expectedGen = providerRevision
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
                if (providerRevision == expectedGen && it.selectedMovie?.id == item.id) {
                    it.copy(selectedMovieDetails = details, isLoadingMovieDetails = false)
                } else it
            }
        }
    }

    fun closeMovieDetails() {
        _uiState.update { it.copy(selectedMovie = null, selectedMovieDetails = null, isLoadingMovieDetails = false) }
    }

    fun openSeriesDetails(item: StreamItem) {
        if (!_uiState.value.allows(LibrarySection.SERIES, item)) return
        val expectedGen = providerRevision
        _uiState.update {
            it.copy(
                selectedSeries = item,
                selectedSeriesDetails = null,
                isLoadingSeriesDetails = true
            )
        }
        val provider = _uiState.value.activeProvider
        viewModelScope.launch {
            val details = loadSeriesDetails(provider, item)
            if (details != null && providerRevision == expectedGen) reviewSeriesEpisodes(item, details, isOpened = true)
            _uiState.update {
                if (providerRevision == expectedGen && it.selectedSeries?.id == item.id) {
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
        val expectedGen = providerRevision
        viewModelScope.launch {
            val programs = runCatching { client.fetchShortEpg(provider, item) }.getOrDefault(emptyList())
            if (providerRevision == expectedGen && programs.isNotEmpty()) {
                _uiState.update {
                    if (providerRevision == expectedGen) {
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
        val expectedGen = providerRevision
        val expectedProfileRev = profileRevision
        val expectedCatalogRev = catalogRevision
        playbackResolveJob?.cancel()
        val state = _uiState.value
        val offline = state.activePlayback?.takeIf { it.isOffline && section == LibrarySection.SERIES && it.providerAccountKey != state.activeProvider.accountKey }
        if (offline != null && offline.episodeQueue.any { it.id == item.id }) {
            // The next episode of a download from another provider must not be looked up at this one.
            state.downloads.firstOrNull { it.id == Downloads.idFor(offline.providerAccountKey, section, item.id) }?.let(::playDownload)
            return
        }
        val downloaded = state.download(section, item.id)?.takeIf { downloads.localFile(it) != null }
        val catalogLoaded = state.items.values.any { it.isNotEmpty() }
        if (downloaded != null && !isInCatalog(state, downloaded)) return playDownload(downloaded)
        if (!catalogLoaded) return
        val lookupDeferred = currentCatalogLookup()
        playbackResolveJob = viewModelScope.launch {
            // Stale provider/profile → drop. Same provider/profile but refreshed catalog → re-resolve against the new one.
            fun superseded(): Boolean {
                if (providerRevision != expectedGen || profileRevision != expectedProfileRev) return true
                if (catalogRevision != expectedCatalogRev) {
                    startPlayback(
                        section, item, forceFullQuality, seriesId, seriesName, seasonNumber,
                        episodeQueue, startFromBeginning, overrideStartPositionMs
                    )
                    return true
                }
                return false
            }
            val provider = state.activeProvider
            // Defense-in-depth: never let a stale/foreign provider item reach ExoPlayer/Media3.
            // Always resolve playback from the MATCHED live catalog item rather than the stale argument.
            val lookup = lookupDeferred.await()
            if (superseded()) return@launch
            val isKids = state.activeProfile.isKids
            fun kidsAllows(target: LibrarySection, candidate: StreamItem): Boolean =
                !isKids || OzOTVUiState.isKidsSafeItem(candidate, state.categories[target].orEmpty())
            if (!kidsAllows(section, item)) return@launch
            if (section == LibrarySection.SERIES && !seriesId.isNullOrBlank()) {
                val parentSeries = lookup.byId[LibrarySection.SERIES]?.get(seriesId)
                if (isKids && (parentSeries == null || !kidsAllows(LibrarySection.SERIES, parentSeries))) return@launch
            }
            val series = seriesId?.takeIf { section == LibrarySection.SERIES && it.isNotBlank() }
                ?.let { lookup.byId[LibrarySection.SERIES]?.get(it) ?: return@launch }
            // Episodes already loaded for this series, from its page or the episode that is playing.
            var details = series?.let { s -> state.selectedSeriesDetails?.takeIf { it.seriesId == s.id && it.seasons.isNotEmpty() } }
            val carried = state.activePlayback?.takeIf { series != null && it.series?.id == series.id && it.hasFullSeriesQueue }
            val verifiedItem: StreamItem = if (series != null) {
                val known = details?.allEpisodes ?: carried?.episodeQueue
                known?.firstOrNull { it.id == item.id }
                    ?: downloaded?.item
                    ?: ProviderCatalogReconciler.findInCatalog(LibrarySection.SERIES, item, lookup)
                    ?: item.takeIf { it.directSource.isNullOrBlank() && provider.sourceType == ProviderSourceType.XTREAM }
                    ?: run {
                        // A saved episode with its own link must come from the provider again, never from storage.
                        details = loadSeriesDetails(provider, series)
                        if (superseded()) return@launch
                        details?.allEpisodes?.firstOrNull { it.id == item.id } ?: return@launch
                    }
            } else {
                ProviderCatalogReconciler.findInCatalog(section, item, lookup) ?: return@launch
            }
            if (!kidsAllows(section, verifiedItem)) return@launch
            var chosenItem = verifiedItem
            var lowDataLabel: String? = null
            var usedSibling = false

            if (downloaded == null && !forceFullQuality && state.isLowDataEffective && (section == LibrarySection.LIVE || section == LibrarySection.MOVIES)) {
                val pool = state.items[section].orEmpty()
                val match = withContext(Dispatchers.Default) {
                    LowDataVariantMatcher.preferredLowDataVariant(verifiedItem, pool)
                }
                if (superseded()) return@launch
                if (match != null && kidsAllows(section, match.variant)) {
                    chosenItem = match.variant
                    lowDataLabel = "Low Data · ${match.qualityLabel}"
                    usedSibling = true
                } else {
                    lowDataLabel = "Low Data · 480p Cap"
                }
            }

            if (superseded()) return@launch
            if (!kidsAllows(section, chosenItem)) return@launch
            val localFile = downloaded?.let(downloads::localFile)
            val resolvedUrl = localFile?.let { Uri.fromFile(it).toString() }
                ?: XtreamUrlResolver.resolvePlaybackUrl(chosenItem, section, provider) ?: return@launch
            val startMs = when {
                overrideStartPositionMs != null -> overrideStartPositionMs.coerceAtLeast(0L)
                section == LibrarySection.LIVE || startFromBeginning -> 0L
                else -> state.resumePositionMs(section, verifiedItem, series?.id)
            }

            if (section == LibrarySection.LIVE) {
                fetchShortEpgIfNeeded(verifiedItem)
            }

            val queue = details?.allEpisodes ?: carried?.episodeQueue ?: episodeQueue.ifEmpty { listOf(verifiedItem) }
            val seasons = details?.seasonByEpisodeId ?: carried?.seasonByEpisodeId ?: series?.let { downloadedEpisodes(state, provider.accountKey, it.id) }.orEmpty()
                .mapNotNull { episode -> episode.seasonNumber?.let { episode.item.id to it } }.toMap()
            val hasFullQueue = series != null && (details != null || carried != null) && queue.any { it.id == verifiedItem.id }
            val season = seasons[verifiedItem.id] ?: seasonNumber
            _uiState.update {
                it.copy(
                    activePlayback = PlaybackRequest(
                        section = section,
                        item = verifiedItem,
                        resolvedUrl = resolvedUrl,
                        startPositionMs = startMs,
                        seriesId = seriesId,
                        seriesName = seriesName ?: series?.name,
                        seasonNumber = season,
                        episodeQueue = if (series != null) queue else episodeQueue,
                        series = series,
                        seasonByEpisodeId = seasons,
                        hasFullSeriesQueue = hasFullQueue,
                        lowDataLabel = lowDataLabel,
                        usedLowDataSibling = usedSibling,
                        providerAccountKey = provider.accountKey,
                        profileId = state.activeProfile.id,
                        isOffline = localFile != null,
                        liveHlsFallbackUrl = if (section == LibrarySection.LIVE) {
                            XtreamUrlResolver.resolveXtreamLiveHlsFallback(chosenItem, provider)
                        } else null
                    )
                )
            }
            if (section != LibrarySection.LIVE) {
                recordPlaybackStart(section, series ?: verifiedItem, verifiedItem.takeIf { series != null }, season)
            }
            if (series != null && !hasFullQueue) {
                // Started from Home: load the rest of the series so the next episode, in any season, can follow.
                val loaded = loadSeriesDetails(provider, series) ?: return@launch
                if (providerRevision != expectedGen || profileRevision != expectedProfileRev) return@launch
                val episodes = loaded.allEpisodes
                _uiState.update { ui ->
                    val playing = ui.activePlayback
                    if (playing?.series?.id != series.id || episodes.none { it.id == playing.item.id }) ui
                    else ui.copy(
                        activePlayback = playing.copy(
                            episodeQueue = episodes,
                            seasonByEpisodeId = loaded.seasonByEpisodeId,
                            seasonNumber = loaded.seasonByEpisodeId[playing.item.id] ?: playing.seasonNumber,
                            hasFullSeriesQueue = true
                        )
                    )
                }
            }
        }
    }

    // --- Subtitles and Trakt ---

    private val subtitles = SubtitleSearch(XtreamClient.sharedHttpClient, java.io.File(application.cacheDir, "subtitles"))

    private val subtitleLanguage: String
        get() = _uiState.value.settings.preferredSubtitleLanguage.takeUnless { it == "off" || it == "system" } ?: L10n.resolve(_uiState.value.settings.appLanguage)

    /** Null when the search service can't be reached. */
    suspend fun searchSubtitles(request: PlaybackRequest): List<SubtitleResult>? = try {
        val title = Titles.lookup(request.series?.name ?: request.seriesName ?: request.item.name)
        subtitles.search(title, request.seasonNumber.takeIf { request.series != null }, request.item.episodeNumber.takeIf { request.series != null }, subtitleLanguage)
    } catch (error: java.io.IOException) {
        Log.w("OzOTVSubtitles", "Search failed: ${error.javaClass.simpleName}")
        null
    }

    suspend fun downloadSubtitle(result: SubtitleResult): DownloadedSubtitle? = try {
        val text = subtitles.download(result, subtitleLanguage)
        DownloadedSubtitle(subtitles.save(text, result.format, 0L), text, result.format, subtitleLanguage)
    } catch (error: java.io.IOException) {
        Log.w("OzOTVSubtitles", "Download failed: ${error.javaClass.simpleName}")
        null
    }

    suspend fun withSubtitleDelay(subtitle: DownloadedSubtitle, delayMs: Long): DownloadedSubtitle =
        subtitle.copy(file = subtitles.save(subtitle.text, subtitle.format, delayMs), delayMs = delayMs)

    private val _trakt = MutableStateFlow(TraktConfig())
    val trakt: StateFlow<TraktConfig> = _trakt.asStateFlow()
    private var scrobbleJob: Job? = null
    private var lastScrobble: Pair<String, Trakt.Action>? = null

    fun updateTrakt(config: TraktConfig) {
        if (_uiState.value.activeProfile.isKids) return
        store.saveTrakt(config)
        _trakt.value = config
    }

    /** Buffering also looks like a pause, so only a state that lasts is reported. */
    fun scrobble(request: PlaybackRequest, action: Trakt.Action, positionMs: Long, durationMs: Long) {
        val config = _trakt.value
        if (!config.isReady || request.section == LibrarySection.LIVE || durationMs <= 0L || _uiState.value.activeProfile.isKids) return
        val key = request.item.entryId(request.section)
        scrobbleJob?.cancel()
        if (lastScrobble == key to action || (action != Trakt.Action.START && lastScrobble?.first != key)) return
        val name = request.series?.name ?: request.seriesName ?: request.item.name
        val call = Trakt.request(
            config, action, Titles.lookup(name), if (request.series == null) request.item.releaseYear ?: Titles.year(name) else null,
            request.seasonNumber, request.item.episodeNumber.takeIf { request.section == LibrarySection.SERIES }, positionMs * 100.0 / durationMs
        ) ?: return
        scrobbleJob = viewModelScope.launch {
            if (action != Trakt.Action.STOP) delay(3_000L)
            lastScrobble = if (action == Trakt.Action.STOP) null else key to action
            withContext(Dispatchers.IO + NonCancellable) {
                try {
                    XtreamClient.sharedHttpClient.newCall(call).execute().use { if (!it.isSuccessful) Log.w("OzOTVTrakt", "Trakt answered HTTP ${it.code}") }
                } catch (error: java.io.IOException) {
                    Log.w("OzOTVTrakt", "Could not reach Trakt: ${error.javaClass.simpleName}")
                }
            }
        }
    }

    // --- TV guide, catch-up, reminders ---

    private val _guide = MutableStateFlow(GuideState())
    val guide: StateFlow<GuideState> = _guide.asStateFlow()
    private var guideJob: Job? = null
    private var guideAccountKey: String? = null
    private var playlistGuideUrl: String? = null

    /** Guides can be tens of megabytes, so on mobile data one is only downloaded when the user asks with [force]. */
    fun loadGuide(force: Boolean = false) {
        val state = _uiState.value
        val provider = state.activeProvider
        val url = client.guideUrl(provider, playlistGuideUrl) ?: return
        val channels = state.items[LibrarySection.LIVE].orEmpty()
        if (channels.isEmpty() || (guideJob?.isActive == true && guideAccountKey == provider.accountKey)) return
        val hash = LocalStore.providerScopeHash(url)
        fun isFresh(guide: TvGuide?) = guide != null && guide.sourceUrlHash == hash && System.currentTimeMillis() - guide.fetchedAtMs < GUIDE_MAX_AGE_MS
        if (!force && guideAccountKey == provider.accountKey && isFresh(_guide.value.guide)) return
        guideJob?.cancel()
        if (guideAccountKey != provider.accountKey) _guide.value = GuideState()
        guideAccountKey = provider.accountKey
        guideJob = viewModelScope.launch {
            if (_guide.value.guide == null) {
                withContext(Dispatchers.IO) { store.loadGuide(provider.accountKey) }?.takeIf { it.sourceUrlHash == hash }?.let { saved ->
                    _guide.update { it.copy(guide = saved) }
                }
            }
            if (!force && (isFresh(_guide.value.guide) || _uiState.value.isNetworkMetered)) return@launch
            _guide.update { it.copy(isLoading = true, error = null) }
            try {
                val loaded = client.fetchGuide(url, channels, hash)
                if (loaded.programs.isEmpty()) {
                    _guide.update { it.copy(error = /* l10n */ "The guide has no programs for your channels.") }
                } else {
                    _guide.update { it.copy(guide = loaded) }
                    withContext(Dispatchers.IO) { store.saveGuide(provider.accountKey, loaded) }
                }
            } catch (error: java.io.IOException) {
                Log.w("OzOTVGuide", "Guide download failed: ${error.javaClass.simpleName}")
                _guide.update { it.copy(error = /* l10n */ "Could not download the guide. Check the connection and try again.") }
            } finally {
                _guide.update { it.copy(isLoading = false) }
            }
        }
    }

    fun startCatchUp(channel: StreamItem, program: EpgProgram) {
        val state = _uiState.value
        if (state.visibleItems[LibrarySection.LIVE].orEmpty().none { it.id == channel.id }) return
        val url = CatchUp.url(channel, program, state.activeProvider) ?: return
        playbackResolveJob?.cancel()
        _uiState.update {
            it.copy(
                activePlayback = PlaybackRequest(
                    section = LibrarySection.LIVE, item = channel, resolvedUrl = url, seriesName = program.title,
                    providerAccountKey = state.activeProvider.accountKey, profileId = state.activeProfile.id, catchUp = program
                )
            )
        }
    }

    fun reminderId(channel: StreamItem, program: EpgProgram) =
        LocalStore.providerScopeHash("${_uiState.value.activeProvider.accountKey}|${_uiState.value.activeProfile.id}|${channel.id}|${program.startEpochSec}")

    fun toggleReminder(channel: StreamItem, program: EpgProgram) {
        val id = reminderId(channel, program)
        val current = _uiState.value.reminders
        val updated = if (current.any { it.id == id }) {
            Reminders.cancel(getApplication(), id)
            current.filterNot { it.id == id }
        } else {
            val reminder = ProgramReminder(id, _uiState.value.activeProvider.accountKey, _uiState.value.activeProfile.id, channel.id, channel.name, program.title, program.startEpochSec)
            Reminders.schedule(getApplication(), reminder)
            (current + reminder).sortedBy { it.startEpochSec }.take(40)
        }
        store.saveReminders(updated)
        _uiState.update { it.copy(reminders = updated) }
    }

    private var pendingReminderId: String? = null

    /** Opens the channel of a tapped reminder, once its provider's channels are loaded. */
    fun openReminder(id: String) {
        pendingReminderId = id
        openPendingReminder()
    }

    private fun openPendingReminder() {
        val state = _uiState.value
        if (!state.isHydrated) return
        val reminder = state.reminders.firstOrNull { it.id == pendingReminderId }
        val channels = state.visibleItems[LibrarySection.LIVE].orEmpty()
        if (reminder != null && reminder.accountKey == state.activeProvider.accountKey && channels.isEmpty()) return
        // Otherwise it is used or dropped now, so it can't start a channel out of the blue later.
        pendingReminderId = null
        if (reminder == null || reminder.accountKey != state.activeProvider.accountKey) return
        if (System.currentTimeMillis() / 1_000L > reminder.startEpochSec + 3 * 3_600L) return
        channels.firstOrNull { it.id == reminder.channelId }?.let { startPlayback(LibrarySection.LIVE, it) }
    }

    // --- Categories and channel lists ---

    fun setCategoryHidden(key: String, isHidden: Boolean) = editProfileData {
        it.copy(
            hiddenCategories = if (isHidden) it.hiddenCategories + key else it.hiddenCategories - key, hiddenCategoriesUpdatedAtMs = System.currentTimeMillis()
        )
    }

    fun setCategoryPinned(key: String, isPinned: Boolean) = editProfileData {
        it.copy(
            pinnedCategories = if (isPinned) it.pinnedCategories + key else it.pinnedCategories - key, pinnedCategoriesUpdatedAtMs = System.currentTimeMillis()
        )
    }

    private fun editChannelLists(change: (List<ChannelList>, Long) -> List<ChannelList>) = editProfileData {
        val now = System.currentTimeMillis()
        it.copy(channelLists = change(it.channelLists, now), channelListsUpdatedAtMs = now)
    }

    fun createChannelList(name: String, channelId: String?) =
        editChannelLists { lists, now -> lists + ChannelList(UUID.randomUUID().toString(), name, listOfNotNull(channelId), now) }

    fun deleteChannelList(id: String) = editChannelLists { lists, _ -> lists.filterNot { it.id == id } }

    fun toggleInChannelList(id: String, channelId: String) = editChannelLists { lists, now ->
        lists.map { list ->
            if (list.id != id) list
            else list.copy(channelIds = if (channelId in list.channelIds) list.channelIds - channelId else list.channelIds + channelId, updatedAtMs = now)
        }
    }

    // --- Discover ---

    private var discoverCache: Pair<List<Any?>, DiscoverResult>? = null

    /** Builds the Discover lists, or returns the last ones if nothing they depend on has changed. */
    suspend fun discover(): DiscoverResult {
        val state = _uiState.value
        val data = state.profileData
        val key = listOf(catalogRevision, profileRevision, data.taste, data.watchedIds, data.dismissedIds, data.hiddenCategories, data.favourites.map { it.entryId }, data.watchHistory.map { it.entryId })
        discoverCache?.let { (cachedKey, result) -> if (cachedKey == key) return result }
        val result = withContext(Dispatchers.Default) {
            Discover.build(LibrarySection.entries.associateWith(state::filteredItems), state.visibleCategories, data, OzOTVUiState::isAdultOrMatureCategory)
        }
        discoverCache = key to result
        return result
    }

    suspend fun playSomething(vibe: Vibe, excluding: Set<String>): DiscoverPick? {
        val state = _uiState.value
        return withContext(Dispatchers.Default) {
            Discover.playSomething(LibrarySection.entries.associateWith(state::filteredItems), state.visibleCategories, state.profileData, vibe, excluding, OzOTVUiState::isAdultOrMatureCategory)
        }
    }

    fun updateTaste(change: (TasteProfile) -> TasteProfile) {
        editProfileData { it.copy(taste = change(it.taste).copy(preferencesUpdatedAtMs = System.currentTimeMillis())) }
    }

    fun setLoved(section: LibrarySection, item: StreamItem, isLoved: Boolean) {
        val id = item.entryId(section)
        editProfileData {
            it.copy(taste = it.taste.copy(
                lovedIds = if (isLoved) it.taste.lovedIds + id else it.taste.lovedIds - id, dislikedIds = it.taste.dislikedIds - id,
                updatedAtMs = System.currentTimeMillis()
            ))
        }
    }

    fun setNotInterested(section: LibrarySection, item: StreamItem) {
        val id = item.entryId(section)
        editProfileData { it.copy(dismissedIds = it.dismissedIds + id, taste = it.taste.copy(lovedIds = it.taste.lovedIds - id, updatedAtMs = System.currentTimeMillis())) }
    }

    fun resetNotInterested() = editProfileData {
        it.copy(dismissedIds = emptySet(), taste = it.taste.copy(dislikedIds = emptySet(), updatedAtMs = System.currentTimeMillis()))
    }

    // --- Downloads ---

    fun download(section: LibrarySection, item: StreamItem, series: StreamItem? = null, seasonNumber: Int? = null) {
        val state = _uiState.value
        if (!state.isHydrated || state.activeProfile.isKids || section == LibrarySection.LIVE || state.activeProvider.sourceType == ProviderSourceType.DEMO) return
        downloads.add(state.activeProvider.accountKey, section, item, series, seasonNumber)
    }

    fun pauseDownload(id: String) = downloads.pause(id)
    fun resumeDownload(id: String) = downloads.resume(id)
    fun deleteDownload(id: String) {
        if (!_uiState.value.activeProfile.isKids) downloads.delete(id)
    }

    /** Works without a connection or a loaded library. */
    fun playDownload(entry: DownloadEntry) {
        val state = _uiState.value
        if (state.visibleDownloads.none { it.id == entry.id }) return
        // The provider may have moved the title to an adult category since it was downloaded.
        val title = entry.series ?: entry.item
        val listed = if (state.activeProfile.isKids) state.items[entry.section]?.firstOrNull { it.id == title.id } else null
        if (listed != null && !state.allows(entry.section, listed)) return
        val file = downloads.localFile(entry) ?: return
        playbackResolveJob?.cancel()
        val isActiveAccount = entry.accountKey == state.activeProvider.accountKey
        val episodes = entry.series?.let { downloadedEpisodes(state, entry.accountKey, it.id) }.orEmpty()
        if (isActiveAccount && isInCatalog(state, entry)) {
            // Plays the same file, and loads the whole series when there's a connection so nothing is skipped after it.
            startPlayback(
                entry.section, entry.item, seriesId = entry.series?.id, seriesName = entry.series?.name, seasonNumber = entry.seasonNumber,
                episodeQueue = episodes.map { it.item }
            )
            return
        }
        _uiState.update {
            it.copy(
                activePlayback = PlaybackRequest(
                    section = entry.section,
                    item = entry.item,
                    resolvedUrl = Uri.fromFile(file).toString(),
                    startPositionMs = if (isActiveAccount) state.resumePositionMs(entry.section, entry.item, entry.series?.id) else 0L,
                    seriesId = entry.series?.id,
                    seriesName = entry.series?.name,
                    seasonNumber = entry.seasonNumber,
                    episodeQueue = episodes.map { episode -> episode.item },
                    series = entry.series,
                    seasonByEpisodeId = episodes.mapNotNull { e -> e.seasonNumber?.let { n -> e.item.id to n } }.toMap(),
                    providerAccountKey = entry.accountKey,
                    profileId = state.activeProfile.id,
                    isOffline = true
                )
            )
        }
        if (isActiveAccount) recordPlaybackStart(entry.section, entry.series ?: entry.item, entry.item.takeIf { entry.series != null }, entry.seasonNumber)
    }

    private fun downloadedEpisodes(state: OzOTVUiState, accountKey: String, seriesId: String): List<DownloadEntry> = state.downloads
        .filter { it.accountKey == accountKey && it.series?.id == seriesId && it.status == DownloadStatus.DONE && state.allows(it.section, it.item) }
        .sortedWith(compareBy({ it.seasonNumber ?: 0 }, { it.item.episodeNumber ?: 0 }))

    private fun isInCatalog(state: OzOTVUiState, entry: DownloadEntry): Boolean {
        val id = (entry.series ?: entry.item).id
        return state.items[entry.section].orEmpty().any { it.id == id }
    }

    /** Set when a series finished without its full episode list, so the next check has to find what comes after. */
    private var needsEpisodeCheck = false

    /** Plays a title from Up Next where the user left off. */
    fun resume(entry: WatchHistoryEntry) = startPlayback(
        section = entry.section,
        item = entry.playableItem,
        seriesId = entry.item.id.takeIf { entry.episode != null },
        seriesName = entry.item.name.takeIf { entry.episode != null },
        seasonNumber = entry.seasonNumber
    )

    fun closePlayback() {
        playbackResolveJob?.cancel()
        _uiState.update { it.copy(activePlayback = null) }
        scheduleSync()
        if (needsEpisodeCheck) {
            needsEpisodeCheck = false
            lastEpisodeScan.clear()
            scanNewEpisodesIfNeeded()
        }
    }

    fun recordPlaybackProgress(
        request: PlaybackRequest,
        positionMs: Long,
        durationMs: Long,
        forcePersist: Boolean = false
    ) {
        if (!isHydrated || request.catchUp != null) return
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

        if (request.section == LibrarySection.LIVE) {
            editProfileData { data ->
                data.copy(recentChannelsMs = ProfileDataBundle.trimmedRecent(data.recentChannelsMs + (request.item.id to System.currentTimeMillis())))
            }
            return
        }
        val title = request.series ?: request.item
        val titleId = title.entryId(request.section)
        editProfileData { data ->
            val history = if (data.watchHistory.any { it.entryId == titleId }) data.watchHistory else {
                WatchHistory.recordStart(
                    data.watchHistory, request.section, title, request.item.takeIf { request.series != null }, request.seasonNumber
                )
            }
            val next = request.series?.let {
                WatchHistory.nextUnwatched(
                    request.item.id, request.episodeQueue, history.firstOrNull { it.entryId == titleId }, allowWrap = request.hasFullSeriesQueue
                )?.takeIf(request::mayFollow)
            }
            val updated = WatchHistory.updateProgress(
                history, titleId, request.item.id, positionMs, durationMs, next, next?.let { request.seasonByEpisodeId[it.id] }
            )
            val hasEnded = updated.firstOrNull { it.entryId == titleId }?.isNearlyComplete == true
            val isFinished = hasEnded && (request.series == null || request.hasFullSeriesQueue && next == null)
            // Without the full list, forget what was counted: the next check then puts the following episode in Up Next.
            val isUnsure = hasEnded && request.series != null && !request.hasFullSeriesQueue && next == null
            if (isUnsure) needsEpisodeCheck = true
            data.copy(
                watchHistory = updated,
                knownEpisodeCounts = if (isUnsure) data.knownEpisodeCounts - title.id else data.knownEpisodeCounts,
                episodeChecks = if (isUnsure) data.episodeChecks - title.id else data.episodeChecks,
                watchedIds = if (isFinished) data.watchedIds + titleId else data.watchedIds
            )
        }
    }

    /** Applies an edit to the active profile's lists, publishes it in the same frame and saves edits in order. */
    private fun editProfileData(fromSync: Boolean = false, transform: (ProfileDataBundle) -> ProfileDataBundle) {
        val state = _uiState.value
        val updated = transform(state.profileData)
        if (!state.isHydrated || updated == state.profileData) return
        profileDataRevision += 1L
        _uiState.update {
            it.copy(
                profileData = updated,
                watchHistoryByEntryId = updated.watchHistory.associateBy { h -> h.entryId },
                favouriteIds = updated.favourites.mapTo(HashSet()) { f -> f.entryId },
                watchLaterIds = updated.watchLater.mapTo(HashSet()) { w -> w.entryId }
            )
        }
        val profileId = state.activeProfile.id
        val accountKey = state.activeProvider.accountKey
        viewModelScope.launch(profileSaveDispatcher) { store.saveProfileData(profileId, accountKey, updated) }
        // Playback saves its position every few seconds; those are shared when the player closes.
        if (!fromSync && state.activePlayback == null) scheduleSync()
    }

    private suspend fun loadSeriesDetails(provider: ProviderProfile, series: StreamItem): SeriesDetails? =
        runCatching { client.fetchSeriesDetails(provider, series) }
            .onFailure { if (it is kotlinx.coroutines.CancellationException) throw it }
            .getOrNull()?.copy(seriesId = series.id)?.let { details ->
                val state = _uiState.value
                if (!state.activeProfile.isKids) details else details.copy(
                    seasons = details.seasons.map { season -> season.copy(episodes = season.episodes.filter { state.allows(LibrarySection.SERIES, it) }) }
                        .filter { it.episodes.isNotEmpty() }
                )
            }

    // --- Up Next ---

    private fun recordPlaybackStart(section: LibrarySection, title: StreamItem, episode: StreamItem?, seasonNumber: Int?) {
        val titleId = title.entryId(section)
        editProfileData { data ->
            val announced = data.newEpisodeAlerts.firstOrNull { it.seriesId == title.id }?.episodeId
            val started = data.copy(
                watchHistory = WatchHistory.recordStart(data.watchHistory, section, title, episode, seasonNumber),
                historyDeletedAtMs = data.historyDeletedAtMs - titleId,
                watchedIds = data.watchedIds - titleId,
                dismissedIds = data.dismissedIds - titleId
            )
            // Playing an older episode leaves the announced one pending.
            if (section == LibrarySection.SERIES && (announced == null || announced == episode?.id)) started.clearingAlert(title.id) else started
        }
    }

    /** Remembers the announced episodes as seen so the next scan doesn't announce them again. */
    private fun ProfileDataBundle.clearingAlert(seriesId: String): ProfileDataBundle {
        val alert = newEpisodeAlerts.firstOrNull { it.seriesId == seriesId } ?: return this
        return copy(
            newEpisodeAlerts = newEpisodeAlerts - alert,
            newEpisodeAlertsUpdatedAtMs = System.currentTimeMillis(),
            knownEpisodeCounts = knownEpisodeCounts + (seriesId to maxOf(knownEpisodeCounts[seriesId] ?: 0, alert.latestEpisodeCount))
        )
    }

    fun setEpisodesWatched(series: StreamItem, episodes: List<StreamItem>, watched: Boolean) {
        val details = _uiState.value.selectedSeriesDetails?.takeIf { it.seriesId == series.id }
        val all = details?.allEpisodes ?: episodes
        val seasons = details?.seasonByEpisodeId.orEmpty()
        val titleId = series.entryId(LibrarySection.SERIES)
        editProfileData { data ->
            val history = WatchHistory.setEpisodesWatched(data.watchHistory, series, episodes, watched, all, { seasons[it] })
            val entry = history.firstOrNull { it.entryId == titleId } ?: return@editProfileData data
            val isFinished = all.all { entry.isEpisodeWatched(it.id) }
            val announced = data.newEpisodeAlerts.firstOrNull { it.seriesId == series.id }?.episodeId
            val updated = data.copy(
                watchHistory = history,
                historyDeletedAtMs = data.historyDeletedAtMs - titleId,
                watchedIds = if (isFinished) data.watchedIds + titleId else data.watchedIds - titleId,
                dismissedIds = data.dismissedIds - titleId
            )
            if (isFinished || announced?.let(entry::isEpisodeWatched) == true) updated.clearingAlert(series.id) else updated
        }
    }

    fun removeFromUpNext(section: LibrarySection, title: StreamItem) {
        val titleId = title.entryId(section)
        editProfileData { data ->
            val count = data.newEpisodeAlerts.firstOrNull { it.seriesId == title.id }?.latestEpisodeCount ?: data.knownEpisodeCounts[title.id]
            val updated = data.copy(watchHistory = WatchHistory.removeFromUpNext(data.watchHistory, titleId, count))
            if (section == LibrarySection.SERIES) updated.clearingAlert(title.id) else updated
        }
    }

    fun removeFromHistory(section: LibrarySection, title: StreamItem) {
        val titleId = title.entryId(section)
        editProfileData { data ->
            val updated = data.copy(
                watchHistory = data.watchHistory.filter { it.entryId != titleId },
                historyDeletedAtMs = data.historyDeletedAtMs + (titleId to System.currentTimeMillis()),
                watchedIds = data.watchedIds - titleId
            )
            if (section == LibrarySection.SERIES) updated.clearingAlert(title.id) else updated
        }
    }

    fun markAlreadyWatched(section: LibrarySection, title: StreamItem) {
        val titleId = title.entryId(section)
        editProfileData { data ->
            val updated = data.copy(
                watchHistory = WatchHistory.markAlreadyWatched(data.watchHistory, section, title, data.historyClearedAtMs),
                historyDeletedAtMs = data.historyDeletedAtMs - titleId,
                watchedIds = data.watchedIds + titleId,
                dismissedIds = data.dismissedIds - titleId,
                episodeChecks = data.episodeChecks - title.id
            )
            if (section == LibrarySection.SERIES) updated.clearingAlert(title.id) else updated
        }
        if (section != LibrarySection.SERIES) return
        // Record which episodes this covers right away; if it fails, the series goes first in the next scan.
        val gen = providerRevision
        val profile = profileRevision
        val provider = _uiState.value.activeProvider
        viewModelScope.launch {
            val details = loadSeriesDetails(provider, title) ?: return@launch
            if (providerRevision == gen && profileRevision == profile) reviewSeriesEpisodes(title, details, isOpened = false)
        }
    }

    /** Compares a freshly loaded episode list with what this profile has seen. [isOpened] means the user is looking at it. */
    private fun reviewSeriesEpisodes(series: StreamItem, details: SeriesDetails, isOpened: Boolean) {
        val episodes = details.allEpisodes
        if (episodes.isEmpty()) return
        val titleId = series.entryId(LibrarySection.SERIES)
        val seasons = details.seasonByEpisodeId
        val now = System.currentTimeMillis()
        editProfileData { data ->
            val entry = data.watchHistory.firstOrNull { it.entryId == titleId }
            val existing = data.newEpisodeAlerts.firstOrNull { it.seriesId == series.id }
            // The watched flag can outlive a removal made on another device; the removal wins.
            val isMarkedWatched = titleId in data.watchedIds && titleId !in data.historyDeletedAtMs
            var updated = data
            var alert = existing
            var known = maxOf(data.knownEpisodeCounts[series.id] ?: 0, episodes.size)
            fun announce(count: Int, episodeId: String?) {
                known = episodes.size - count
                if (alert?.latestEpisodeCount != episodes.size || alert?.knownEpisodeCount != known || alert?.episodeId != episodeId) {
                    alert = NewEpisodeAlert(series.id, series.name, known, episodes.size, now, episodeId)
                }
            }
            val review = NewEpisodes.review(entry, isMarkedWatched, episodes, data.knownEpisodeCounts[series.id], data.episodeChecks[series.id], existing)
            when {
                review is NewEpisodes.Review.FinishedSeriesHasNew && titleId !in data.dismissedIds -> {
                    updated = updated.copy(
                        watchHistory = WatchHistory.queueNewEpisodes(
                            data.watchHistory, series, review.episodes, episodes, isMarkedWatched,
                            listOfNotNull(data.historyClearedAtMs, data.historyDeletedAtMs[titleId]).maxOrNull(), { seasons[it] }, now
                        ),
                        historyDeletedAtMs = data.historyDeletedAtMs - titleId,
                        watchedIds = data.watchedIds - titleId
                    )
                    // On a first check these are simply the episodes that come next, not new ones.
                    if (isMarkedWatched || data.knownEpisodeCounts[series.id] != null) announce(review.episodes.size, review.episodes.first().id)
                }
                review is NewEpisodes.Review.Grew && titleId !in data.historyDeletedAtMs -> {
                    // An episode already announced stays the pending one when more arrive.
                    announce(review.count, review.queuedEpisodeId ?: existing?.takeIf { !it.isResolved(entry) }?.episodeId)
                }
                else -> {
                    if (review == NewEpisodes.Review.NeedsWatchedSnapshot) {
                        val covered = episodes.mapTo(HashSet()) { it.id }
                        updated = updated.copy(
                            watchHistory = data.watchHistory.map { if (it.entryId == titleId) it.copy(markedWatchedEpisodeIds = covered) else it }
                        )
                    }
                    alert = null
                }
            }
            if (isOpened) {
                // A queued new episode stays announced until it is played, marked watched or removed.
                val current = updated.watchHistory.firstOrNull { it.entryId == titleId }
                if (alert?.let { it.episodeId != null && !it.isResolved(current) } != true) {
                    alert = null
                    known = maxOf(known, episodes.size)
                }
            }
            val alerts = if (alert == existing) data.newEpisodeAlerts else
                listOfNotNull(alert) + data.newEpisodeAlerts.filter { it.seriesId != series.id }
            updated.copy(
                newEpisodeAlerts = alerts,
                newEpisodeAlertsUpdatedAtMs = if (alerts == data.newEpisodeAlerts) data.newEpisodeAlertsUpdatedAtMs else now,
                knownEpisodeCounts = data.knownEpisodeCounts + (series.id to known),
                episodeChecks = data.episodeChecks + (series.id to SeriesEpisodeCheck(now, titleId in updated.watchedIds))
            )
        }
    }

    /** Checks a few series for new episodes, at most every two hours, and works through all of them over time. */
    fun scanNewEpisodesIfNeeded() {
        val state = _uiState.value
        val provider = state.activeProvider
        val scanKey = "${provider.accountKey}|${state.activeProfile.id}"
        val now = SystemClock.elapsedRealtime()
        if (!state.isHydrated || state.isLoading || provider.sourceType != ProviderSourceType.XTREAM) return
        if (episodeScanJob?.isActive == true || lastEpisodeScan[scanKey]?.let { now - it < EPISODE_SCAN_INTERVAL_MS } == true) return
        val catalog = state.items[LibrarySection.SERIES].orEmpty()
        if (catalog.isEmpty()) return
        lastEpisodeScan[scanKey] = now
        val gen = providerRevision
        val profile = profileRevision
        episodeScanJob = viewModelScope.launch {
            delay(4_000L)
            val byId = currentCatalogLookup().await().byId[LibrarySection.SERIES].orEmpty()
            val data = _uiState.value.profileData
            val prefix = "${LibrarySection.SERIES.name}-"
            val candidates = (
                data.watchHistory.filter { it.section == LibrarySection.SERIES }.map { it.item.id } +
                    data.favourites.filter { it.section == LibrarySection.SERIES }.map { it.item.id } +
                    data.watchedIds.filter { it.startsWith(prefix) }.map { it.removePrefix(prefix) }
                ).distinct().filter { "$prefix$it" !in data.dismissedIds && "$prefix$it" !in data.historyDeletedAtMs }
            for (id in NewEpisodes.scanBatch(candidates, data.episodeChecks)) {
                val series = byId[id]
                // Recorded up front so a series that keeps failing can't block the rotation.
                editProfileData {
                    val check = it.episodeChecks[id]?.copy(attemptedAtMs = System.currentTimeMillis()) ?: SeriesEpisodeCheck(System.currentTimeMillis())
                    it.copy(episodeChecks = it.episodeChecks + (id to check))
                }
                val details = series?.let { loadSeriesDetails(provider, it) } ?: continue
                if (providerRevision != gen || profileRevision != profile) return@launch
                reviewSeriesEpisodes(series, details, isOpened = false)
            }
        }
    }

    fun toggleFavourite(section: LibrarySection, item: StreamItem) {
        if (!isHydrated) return
        editProfileData { data -> data.copy(favourites = data.favourites.toggling(section, item), favouritesUpdatedAtMs = System.currentTimeMillis()) }
    }

    private fun List<SavedItemEntry>.toggling(section: LibrarySection, item: StreamItem): List<SavedItemEntry> {
        val entryId = item.entryId(section)
        return if (any { it.entryId == entryId }) filterNot { it.entryId == entryId }
        else listOf(SavedItemEntry(entryId = entryId, section = section, item = item)) + this
    }

    fun toggleWatchLater(section: LibrarySection, item: StreamItem) {
        if (!isHydrated) return
        editProfileData { data -> data.copy(watchLater = data.watchLater.toggling(section, item), watchLaterUpdatedAtMs = System.currentTimeMillis()) }
    }

    // --- Settings ---

    fun setTheme(theme: OzAccentTheme) = editSettings { it.copy(theme = theme) }
    fun setLowDataMode(mode: LowDataMode) = editSettings { it.copy(lowDataMode = mode) }
    fun setAutoPlayNextEpisode(enabled: Boolean) = editSettings { it.copy(autoPlayNextEpisode = enabled) }
    fun setAutomaticDriveAudio(enabled: Boolean) = editSettings { it.copy(automaticDriveAudio = enabled) }
    fun setCarModeEnabled(enabled: Boolean) {
        editSettings { it.copy(carModeEnabled = enabled) }
        if (!enabled) {
            _uiState.update { it.copy(parkedConfirmed = true, drivingAudioOnlyMode = false) }
        }
    }
    // Legacy single-field setters keep their original behaviour (no Kids gate) for existing callers.
    private fun editSettings(transform: (AppSettings) -> AppSettings) {
        if (isHydrated) persistUserSettings(transform(_uiState.value.settings))
    }

    /** Legacy setter: only sets a first PIN (no custom PIN yet). Prefer [updateParentalPin]. */
    fun setParentalPin(pin: String) {
        val clean = pin.filter(Char::isDigit).take(4)
        if (clean.length == 4) {
            updateParentalPin(currentPin = "", newPin = clean)
        }
    }

    /**
     * Public settings editor. Never changes the PIN or active provider/profile, normalises values, and is ignored
     * from a Kids profile.
     */
    fun updateSettings(transform: (AppSettings) -> AppSettings) {
        val state = _uiState.value
        if (!state.isHydrated || state.activeProfile.isKids) return
        val current = state.settings
        val updated = sanitize(transform(current)).copy(
            parentalPin = current.parentalPin,
            activeProviderId = current.activeProviderId,
            activeProfileId = current.activeProfileId
        )
        applySettings(updated)
    }

    fun resetAllSettingsPreservingPin() {
        val state = _uiState.value
        if (!state.isHydrated || state.activeProfile.isKids) return
        val current = state.settings
        applySettings(
            AppSettings(
                parentalPin = current.parentalPin,
                activeProviderId = current.activeProviderId,
                activeProfileId = current.activeProfileId
            )
        )
    }

    fun clearWatchHistory() {
        val state = _uiState.value
        if (!state.isHydrated) return
        lastSavedProgressKey = null
        lastSavedProgressPosMs = -1L
        editProfileData {
            it.copy(
                watchHistory = emptyList(),
                recentChannelsMs = emptyMap(),
                historyClearedAtMs = System.currentTimeMillis(),
                historyDeletedAtMs = emptyMap(),
                newEpisodeAlerts = emptyList(),
                newEpisodeAlertsUpdatedAtMs = System.currentTimeMillis()
            )
        }
    }

    private fun sanitize(settings: AppSettings): AppSettings = settings.copy(
        liveBufferMs = settings.liveBufferMs.coerceIn(250, 30_000),
        skipStepSeconds = settings.skipStepSeconds.coerceIn(5, 600),
        preferredAudioLanguage = settings.preferredAudioLanguage.trim().lowercase().ifEmpty { "system" },
        preferredSubtitleLanguage = settings.preferredSubtitleLanguage.trim().lowercase().ifEmpty { "off" },
        subtitleSize = settings.subtitleSize.lowercase().takeIf { it in SUBTITLE_SIZES } ?: "medium",
        startScreen = settings.startScreen.takeIf { it in AppSettings.START_SCREENS } ?: "home"
    )

    /** Persists settings and keeps car-mode-derived UI flags consistent. */
    private fun applySettings(updated: AppSettings) {
        val wasCarMode = _uiState.value.isCarModeEffective
        persistUserSettings(updated)
        if (wasCarMode && !_uiState.value.isCarModeEffective) {
            _uiState.update { it.copy(parkedConfirmed = true, drivingAudioOnlyMode = false) }
        }
    }

    private fun persistSettings(updated: AppSettings) {
        store.saveSettings(updated)
        _uiState.update { it.copy(settings = updated) }
    }

    /** Saves a change the user made, which other devices should follow. */
    private fun persistUserSettings(updated: AppSettings) {
        val previous = _uiState.value.settings
        if (updated == previous) return
        persistSettings(updated)
        sharedEditRevision += 1L
        if (SyncBundle.sharedFields(updated) == SyncBundle.sharedFields(previous)) return
        syncMemory = syncMemory.copy(settingsUpdatedAtMs = System.currentTimeMillis())
        store.saveSyncMemory(syncMemory)
        scheduleSync()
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
        // viewModelScope is already cancelled here, so pairing teardown must stay synchronous.
        stopPhonePairing()
        chargingTimerJob?.cancel()
        runCatching { connectivity?.unregisterNetworkCallback(networkCallback) }
        super.onCleared()
    }

    private companion object {
        const val PARK_LEASE_MS = 750L
        const val GUIDE_MAX_AGE_MS = 12 * 60 * 60 * 1000L
        const val SYNC_INTERVAL_MS = 15 * 60 * 1000L
        const val EPISODE_SCAN_INTERVAL_MS = 2 * 60 * 60 * 1000L
        const val HYDRATING_PROFILE_ID = "profile-hydrating"
        val SUBTITLE_SIZES = setOf("small", "medium", "large")
    }
}
