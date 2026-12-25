package com.ozotv.byd.sync

import com.ozotv.byd.discover.TasteProfile
import com.ozotv.byd.model.AppSettings
import com.ozotv.byd.model.ChannelList
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.NewEpisodeAlert
import com.ozotv.byd.model.NewEpisodes
import com.ozotv.byd.model.OzAccentTheme
import com.ozotv.byd.model.ProfileDataBundle
import com.ozotv.byd.model.ProviderProfile
import com.ozotv.byd.model.ProviderSourceType
import com.ozotv.byd.model.SavedItemEntry
import com.ozotv.byd.model.StreamItem
import com.ozotv.byd.model.UserProfile
import com.ozotv.byd.model.WatchHistory
import com.ozotv.byd.model.WatchHistoryEntry
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonObjectBuilder
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.security.GeneralSecurityException
import java.security.MessageDigest
import java.util.Base64
import java.util.zip.Deflater
import java.util.zip.Inflater
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

/** Everything this device shares: one entry per profile, plus settings. */
data class SyncState(
    val profiles: List<UserProfile>,
    val profilesUpdatedAtMs: Long,
    val profileData: Map<String, ProfileDataBundle>,
    val settings: AppSettings,
    val settingsUpdatedAtMs: Long,
    /** Shared settings as last received, so ones this app doesn't have are passed back unchanged. */
    val sharedSettings: JsonObject? = null,
    val deletedProfiles: JsonObject = JsonObject(emptyMap())
)

/**
 * Reads and writes the sync format of the iPhone and Apple TV apps (`OzSyncBundle`) and merges it with this device's data.
 * Dates are seconds since 2001, entry IDs are "Series-12" there and "SERIES-12" here.
 */
object SyncBundle {
    private const val APPLE_EPOCH_SECONDS = 978_307_200.0
    private const val DISTANT_PAST = -63_114_076_800.0
    private const val APPLE_MAIN_PROFILE = "default"
    private const val APPLE_KIDS_PROFILE = "kids"
    const val MAIN_PROFILE = "profile-main"
    const val KIDS_PROFILE = "profile-kids"
    private const val MAX_PROFILES = 6

    // --- Account ---

    /**
     * Same values as the Apple apps, which use the server exactly as typed. Both spellings of a trailing slash are returned
     * because the other device may have been set up with either.
     */
    fun accounts(provider: ProviderProfile): List<SyncAccount> {
        val (type, server, user) = when (provider.sourceType) {
            ProviderSourceType.XTREAM -> Triple("xtream", provider.server.trim(), provider.username.trim())
            ProviderSourceType.M3U -> Triple("m3u", provider.m3uUrl.trim(), "")
            ProviderSourceType.DEMO -> return emptyList()
        }
        if (server.isEmpty()) return emptyList()
        val servers = if (type == "m3u") listOf(server) else listOf(server, if (server.endsWith("/")) server.trimEnd('/') else "$server/")
        // A playlist has no password; its link is already part of the identity.
        val password = if (type == "m3u") "" else provider.password.trim()
        return servers.map { "$type|${it.lowercase()}|${user.lowercase()}" }.map { SyncAccount(sha256Prefix(it), SyncSeal.key("$it|$password")) }
    }

    private fun sha256Prefix(raw: String): String =
        MessageDigest.getInstance("SHA-256").digest(raw.toByteArray()).take(16).joinToString("") { "%02x".format(it) }

    fun recordingDeletion(deleted: JsonObject, profileId: String, nowMs: Long) =
        JsonObject(deleted + (appleProfileId(profileId) to date(nowMs)))

    /** Every device ignores a deletion that is older than the profile list, so deletions move along with later edits. */
    fun refreshingDeletions(deleted: JsonObject, remaining: List<UserProfile>, nowMs: Long): JsonObject {
        val existing = remaining.mapTo(HashSet()) { appleProfileId(it.id) }
        return JsonObject(deleted.filterKeys { it !in existing }.mapValues { date(nowMs) })
    }

    // --- Writing ---

    /**
     * An empty bundle that changes nothing on the other device but makes it answer with its own data. Sent first, so lists
     * from before the first sync are combined, not replaced.
     */
    fun greeting(accountKey: String, deviceId: String, deviceName: String, nowMs: Long): JsonObject =
        encode(SyncState(emptyList(), 0L, emptyMap(), AppSettings(), 0L), accountKey, deviceId, deviceName, nowMs)

    fun deviceIdOf(bundle: JsonObject): String? = bundle.string("deviceID")?.ifEmpty { null }

    fun encode(state: SyncState, accountKey: String, deviceId: String, deviceName: String, nowMs: Long): JsonObject = buildJsonObject {
        val shared = state.profiles.filter { it.id != KIDS_PROFILE || state.profileData[it.id]?.isInUse == true }.take(MAX_PROFILES)
        put("schemaVersion", 1)
        put("accountKey", accountKey)
        put("deviceID", deviceId)
        put("deviceName", deviceName)
        put("generatedAt", date(nowMs))
        put("profiles", JsonArray(shared.map(::profileJson)))
        put("profilesUpdatedAt", date(state.profilesUpdatedAtMs))
        put("deletedProfileIDs", state.deletedProfiles)
        putJsonObject("profileData") {
            for (profile in shared) put(appleProfileId(profile.id), snapshotJson(state.profileData[profile.id] ?: ProfileDataBundle()))
        }
        put("sharedSettings", settingsJson(state))
        putJsonObject("epgConfig") {
            put("updatedAt", DISTANT_PAST)
            putJsonObject("manualOverrides") {}
            putJsonObject("channelOffsets") {}
            put("selectedPackIDs", JsonArray(emptyList()))
        }
    }

    private fun snapshotJson(data: ProfileDataBundle): JsonObject = buildJsonObject {
        putJsonObject("taste") {
            val taste = data.taste
            taste.shared?.forEach { (key, value) -> put(key, value) }
            put("contentLanguages", strings(taste.languages))
            put("genres", strings(taste.genres))
            put("excludedGenres", strings(taste.excludedGenres))
            put("moods", strings(taste.moods))
            put("preferredEra", taste.era)
            put("minRating", taste.minRating)
            put("contentMix", taste.contentMix)
            put("lovedItemIDs", strings(taste.lovedIds.map(::appleEntryId)))
            put("dislikedItemIDs", strings(taste.dislikedIds.map(::appleEntryId)))
            put("updatedAt", date(taste.updatedAtMs))
            // As with settings, ours can only win once the other device's choices are known.
            put("preferencesUpdatedAt", date(if (taste.shared == null) 0L else taste.preferencesUpdatedAtMs))
            put("watchedItemIDs", strings(data.watchedIds.map(::appleEntryId)))
            put("dismissedItemIDs", strings(data.dismissedIds.map(::appleEntryId)))
        }
        put("watchHistory", JsonArray(data.watchHistory.filter { it.section != LibrarySection.LIVE }.map(::historyJson)))
        data.historyClearedAtMs?.let { put("historyClearedAt", date(it)) }
        put("deletedHistoryIDs", dates(data.historyDeletedAtMs.mapKeys { appleEntryId(it.key) }))
        put("favourites", envelope(data.favouritesUpdatedAtMs, JsonArray(data.favourites.map(::savedJson))))
        put("watchLater", envelope(data.watchLaterUpdatedAtMs, JsonArray(data.watchLater.map(::savedJson))))
        put("hiddenCategoryKeys", envelope(data.hiddenCategoriesUpdatedAtMs, strings(data.hiddenCategories.map(::appleEntryId))))
        put("pinnedCategoryKeys", envelope(data.pinnedCategoriesUpdatedAtMs, strings(data.pinnedCategories.map(::appleEntryId))))
        put("customChannelLists", envelope(data.channelListsUpdatedAtMs, JsonArray(data.channelLists.map { list ->
            buildJsonObject {
                put("id", list.id)
                put("name", list.name)
                put("channelIDs", strings(list.channelIds))
                put("updatedAt", date(list.updatedAtMs))
            }
        })))
        put("recentLive", envelope(data.recentChannelsMs.values.maxOrNull() ?: 0L, buildJsonObject {
            put("recentChannelIDs", strings(data.recentChannelIds))
            put("channelTunedAt", dates(data.recentChannelsMs))
        }))
        put("newEpisodeAlerts", envelope(data.newEpisodeAlertsUpdatedAtMs, JsonArray(data.newEpisodeAlerts.map(::alertJson))))
    }

    private fun historyJson(entry: WatchHistoryEntry): JsonObject = buildJsonObject {
        put("section", sectionName(entry.section))
        put("item", itemJson(entry.item))
        entry.episode?.let { put("episode", itemJson(it)) }
        entry.seasonNumber?.let { put("seasonNumber", it.toString()) }
        put("positionSeconds", entry.positionMs / 1000.0)
        put("durationSeconds", entry.durationMs / 1000.0)
        put("hiddenFromContinueWatching", entry.hiddenFromContinueWatching)
        put("watchedAt", date(entry.updatedAtMs))
        put("episodePositions", JsonObject(entry.episodePositionsMs.mapValues { JsonPrimitive(it.value / 1000.0) }))
        put("completedEpisodeIDs", strings(entry.completedEpisodeIds))
        put("episodeWatchedDates", dates(entry.episodeWatchedAtMs))
        put("episodeWatchedTombstones", dates(entry.episodeUnwatchedAtMs))
        put("manuallyMarkedWatched", entry.manuallyMarkedWatched)
        entry.markedWatchedEpisodeIds?.let { put("markedWatchedEpisodeIDs", strings(it)) }
        entry.removedAtEpisodeCount?.let { put("removedAtEpisodeCount", it) }
        entry.queuedAtMs?.let { put("queuedAt", date(it)) }
        put("isQueuedNextEpisode", entry.isQueuedNextEpisode)
    }

    private fun itemJson(item: StreamItem): JsonObject = buildJsonObject {
        put("id", item.id)
        put("name", item.name)
        // The Apple apps use stream_id as the item's ID when it is present.
        put("stream_id", item.streamId ?: item.id)
        item.categoryId?.let { put("category_id", it) }
        item.containerExtension?.let { put("container_extension", it) }
        item.episodeNumber?.let { put("episode_num", it) }
        item.directSource?.takeIf { it.isNotBlank() }?.let { put("direct_source", it) }
        item.artwork?.let { put("stream_icon", it) }
        item.backdrop?.let { put("backdrop_path", it) }
        item.rating?.let { put("rating", it) }
        item.addedTimestamp?.let { put("added", it) }
        item.releaseYear?.let { put("year", it.toString()) }
        item.genreText?.let { put("genre", it) }
        item.epgChannelId?.let { put("epg_channel_id", it) }
        if (item.tvArchive) put("tv_archive", true)
        item.tvArchiveDays?.let { put("tv_archive_duration", it) }
        item.catchupSource?.let { put("catchup_source", it) }
    }

    private fun savedJson(entry: SavedItemEntry): JsonObject = buildJsonObject {
        put("section", sectionName(entry.section))
        put("item", itemJson(entry.item))
        put("addedAt", date(entry.savedAtMs))
    }

    private fun alertJson(alert: NewEpisodeAlert): JsonObject = buildJsonObject {
        put("seriesID", alert.seriesId)
        put("seriesName", alert.seriesName)
        put("knownEpisodeCount", alert.knownEpisodeCount)
        put("latestEpisodeCount", alert.latestEpisodeCount)
        put("detectedAt", date(alert.detectedAtMs))
        alert.episodeId?.let { put("episodeID", it) }
    }

    private fun profileJson(profile: UserProfile): JsonObject = buildJsonObject {
        put("id", appleProfileId(profile.id))
        put("name", profile.name)
        put("avatarSymbol", profile.avatarSymbol ?: if (profile.isKids) "figure.and.child.holdinghands" else "person.crop.circle.fill")
        put("accentTheme", profile.accentTheme ?: if (profile.isKids) "amber" else "cyan")
        put("isKids", profile.isKids)
        put("maxRating", profile.maxRating ?: if (profile.isKids) "PG" else "all")
    }

    private fun settingsJson(state: SyncState): JsonObject = buildJsonObject {
        // Until another device's settings have been seen, ours must not win: the fields this app lacks would be reset there.
        val known = state.sharedSettings
        known?.forEach { (key, value) -> put(key, value) }
        put("updatedAt", if (known == null) JsonPrimitive(DISTANT_PAST) else date(state.settingsUpdatedAtMs))
        sharedFields(state.settings).forEach { (key, value) -> put(key, value) }
        // Four zeros mean "no PIN" here but are a real PIN on Apple devices, so theirs is passed back as it was.
        if (state.settings.parentalPin == AppSettings.DEFAULT_PARENTAL_PIN && known?.string("parentalPIN") == AppSettings.DEFAULT_PARENTAL_PIN) {
            put("parentalPIN", AppSettings.DEFAULT_PARENTAL_PIN)
        }
    }

    /** The settings that all devices share. Others, such as downloading on mobile data, belong to this device. */
    fun sharedFields(s: AppSettings): JsonObject = buildJsonObject {
        put("appLanguage", s.appLanguage)
        put("accentTheme", s.theme.name.lowercase())
        put("startScreen", s.startScreen)
        put("defaultSortAlphabetically", s.defaultCategorySortAlpha)
        put("preferredAudioLanguage", s.preferredAudioLanguage)
        put("preferredSubtitleLanguage", s.preferredSubtitleLanguage)
        put("subtitleSize", s.subtitleSize)
        put("subtitleColor", s.subtitleColor)
        put("subtitleBackgroundOpacity", s.subtitleBackground)
        put("autoPlayNextEpisode", s.autoPlayNextEpisode)
        put("showSmartRecommendations", s.showDiscover)
        put("parentalPIN", s.parentalPin.takeIf { it != AppSettings.DEFAULT_PARENTAL_PIN }.orEmpty())
    }

    // --- Merging ---

    /** Returns null when [remote] belongs to another provider account or can't be read. */
    fun merge(local: SyncState, remote: JsonObject, accountKey: String, nowMs: Long = System.currentTimeMillis()): SyncState? {
        if (remote.string("accountKey") != accountKey) return null
        val remoteUpdatedAt = remote.ms("profilesUpdatedAt")
        val remoteIsNewer = remoteUpdatedAt > local.profilesUpdatedAtMs
        val deleted = HashMap<String, Double>()
        for (source in listOf(local.deletedProfiles, remote.obj("deletedProfileIDs") ?: JsonObject(emptyMap()))) {
            source.forEach { (id, at) -> at.asDouble()?.let { deleted.merge(id, it, ::maxOf) } }
        }
        val latestUpdate = maxOf(remoteUpdatedAt, local.profilesUpdatedAtMs)

        val byId = LinkedHashMap<String, UserProfile>()
        local.profiles.forEach { byId[it.id] = it }
        for (element in remote.array("profiles")) {
            val profile = (element as? JsonObject)?.let(::profile) ?: continue
            val existing = byId[profile.id]
            if (existing == null) byId[profile.id] = profile
            else if (remoteIsNewer) byId[profile.id] = profile.copy(avatarColorHex = existing.avatarColorHex)
        }
        val profiles = byId.values.filter { profile ->
            profile.id == MAIN_PROFILE || deleted[appleProfileId(profile.id)]?.let { fromApple(it) >= latestUpdate } != true
        }

        val snapshots = remote.obj("profileData")
        val data = profiles.associate { profile ->
            val mine = local.profileData[profile.id] ?: ProfileDataBundle()
            profile.id to (snapshots?.obj(appleProfileId(profile.id))?.let { mergeProfile(mine, it) } ?: mine)
        }

        val remoteSettings = remote.obj("sharedSettings")
        val settingsAt = remoteSettings?.ms("updatedAt") ?: 0L
        val isFirst = local.sharedSettings == null
        // The first time, the other device's settings are adopted unless only this device's were ever changed.
        val takeSettings = remoteSettings != null &&
            (settingsAt > local.settingsUpdatedAtMs || isFirst && (settingsAt > 0L || local.settingsUpdatedAtMs == 0L))
        val mergedSettings = if (takeSettings) applySettings(local.settings, remoteSettings!!, isFirst) else local.settings
        // A PIN kept from before the first sync counts as set now, so it wins on every device that has none.
        val keepsOwnPin = remoteSettings != null && isFirst && hasOwnPin(local.settings) && isWeakPin(remoteSettings.string("parentalPIN"))
        return local.copy(
            profiles = profiles,
            profilesUpdatedAtMs = latestUpdate,
            profileData = data,
            deletedProfiles = JsonObject(deleted.mapValues { JsonPrimitive(it.value) }),
            settings = mergedSettings,
            settingsUpdatedAtMs = if (keepsOwnPin) maxOf(nowMs, settingsAt + 1_000L) else if (takeSettings) settingsAt else local.settingsUpdatedAtMs,
            sharedSettings = if (takeSettings || isFirst) remoteSettings else local.sharedSettings
        )
    }

    private fun mergeProfile(mine: ProfileDataBundle, theirs: JsonObject): ProfileDataBundle {
        val history = WatchHistory.merge(
            mine.watchHistory, mine.historyClearedAtMs, mine.historyDeletedAtMs,
            theirs.array("watchHistory").mapNotNull { (it as? JsonObject)?.let(::history) },
            theirs["historyClearedAt"]?.asDouble()?.let(::fromApple),
            theirs.dates("deletedHistoryIDs").mapKeys { localEntryId(it.key) }
        )
        val active = WatchHistory.continueWatching(history.entries).filterNot { it.manuallyMarkedWatched }.mapTo(HashSet()) { it.entryId }
        val taste = theirs.obj("taste")

        // Lists from before the first sync are combined, so neither device's are lost. After that the newest one wins.
        val isFirst = !mine.isSyncedProfile
        val (favourites, favouritesAt) = mergeSaved(isFirst, mine.favourites, mine.favouritesUpdatedAtMs, theirs.obj("favourites"))
        val (watchLater, watchLaterAt) = mergeSaved(isFirst, mine.watchLater, mine.watchLaterUpdatedAtMs, theirs.obj("watchLater"))

        fun keys(name: String) = theirs.obj(name)?.array("value").orEmpty().mapNotNull { it.asString()?.let(::localEntryId) }
        val (hidden, hiddenAt) = mergeList(isFirst, mine.hiddenCategories.toList(), mine.hiddenCategoriesUpdatedAtMs, keys("hiddenCategoryKeys"), theirs.obj("hiddenCategoryKeys")) { it }
        val (pinned, pinnedAt) = mergeList(isFirst, mine.pinnedCategories.toList(), mine.pinnedCategoriesUpdatedAtMs, keys("pinnedCategoryKeys"), theirs.obj("pinnedCategoryKeys")) { it }
        val theirLists = theirs.obj("customChannelLists")?.array("value").orEmpty().mapNotNull { (it as? JsonObject)?.let(::channelList) }
        val (lists, listsAt) = mergeList(isFirst, mine.channelLists, mine.channelListsUpdatedAtMs, theirLists, theirs.obj("customChannelLists")) { it.id }

        val recent = theirs.obj("recentLive")?.obj("value")
        val clearedAt = history.clearedAtMs ?: Long.MIN_VALUE
        val channels = HashMap(mine.recentChannelsMs)
        recent?.dates("channelTunedAt")?.forEach { (id, at) -> channels.merge(id, at, ::maxOf) }
        recent?.dates("removedChannelDates")?.forEach { (id, at) -> if ((channels[id] ?: Long.MAX_VALUE) <= at) channels.remove(id) }

        val alerts = theirs.obj("newEpisodeAlerts")
        val alertsAt = alerts?.ms("updatedAt") ?: 0L
        return mine.copy(
            watchHistory = history.entries,
            historyClearedAtMs = history.clearedAtMs,
            historyDeletedAtMs = history.deletedAtMs,
            favourites = favourites,
            favouritesUpdatedAtMs = favouritesAt,
            watchLater = watchLater,
            watchLaterUpdatedAtMs = watchLaterAt,
            hiddenCategories = hidden.toSet(),
            hiddenCategoriesUpdatedAtMs = hiddenAt,
            pinnedCategories = pinned.toSet(),
            pinnedCategoriesUpdatedAtMs = pinnedAt,
            channelLists = lists,
            channelListsUpdatedAtMs = listsAt,
            watchedIds = mine.watchedIds + taste?.array("watchedItemIDs").orEmpty().mapNotNull { it.asString()?.let(::localEntryId) } - active,
            dismissedIds = mine.dismissedIds + taste?.array("dismissedItemIDs").orEmpty().mapNotNull { it.asString()?.let(::localEntryId) },
            taste = if (taste == null) mine.taste else mergeTaste(mine.taste, taste),
            recentChannelsMs = ProfileDataBundle.trimmedRecent(channels.filterValues { it > clearedAt }),
            newEpisodeAlerts = NewEpisodes.mergeAlerts(
                mine.newEpisodeAlerts, mine.newEpisodeAlertsUpdatedAtMs,
                alerts?.array("value").orEmpty().mapNotNull { (it as? JsonObject)?.let(::alert) }, alertsAt, history.entries
            ),
            newEpisodeAlertsUpdatedAtMs = maxOf(alertsAt, mine.newEpisodeAlertsUpdatedAtMs),
            isSyncedProfile = true
        )
    }

    private fun mergeTaste(mine: TasteProfile, theirs: JsonObject): TasteProfile {
        fun ids(key: String) = theirs.array(key).mapNotNullTo(HashSet()) { it.asString()?.let(::localEntryId) }
        fun choices(key: String) = theirs.array(key).mapNotNull { it.asString() }
        val theirsAt = theirs.ms("preferencesUpdatedAt")
        val isNewer = theirs.ms("updatedAt") > mine.updatedAtMs
        val theirLoved = ids("lovedItemIDs")
        val theirDisliked = ids("dislikedItemIDs")
        val loved = if (isNewer) theirLoved + (mine.lovedIds - theirDisliked) else mine.lovedIds + (theirLoved - mine.dislikedIds)
        val disliked = if (isNewer) theirDisliked + (mine.dislikedIds - theirLoved) else mine.dislikedIds + (theirDisliked - mine.lovedIds)
        val merged = mine.copy(
            lovedIds = loved, dislikedIds = disliked, updatedAtMs = maxOf(mine.updatedAtMs, theirs.ms("updatedAt")),
            shared = if (theirsAt >= (mine.shared?.ms("preferencesUpdatedAt") ?: 0L)) theirs else mine.shared
        )
        return if (theirsAt <= mine.preferencesUpdatedAtMs) merged else merged.copy(
            languages = choices("contentLanguages"), genres = choices("genres"), excludedGenres = choices("excludedGenres"), moods = choices("moods"),
            era = theirs.string("preferredEra") ?: "all", minRating = theirs["minRating"]?.asDouble() ?: 0.0,
            contentMix = theirs.string("contentMix") ?: "balanced", preferencesUpdatedAtMs = theirsAt
        )
    }

    private fun mergeSaved(isFirst: Boolean, mine: List<SavedItemEntry>, mineAt: Long, theirs: JsonObject?): Pair<List<SavedItemEntry>, Long> =
        mergeList(isFirst, mine, mineAt, theirs?.array("value").orEmpty().mapNotNull { (it as? JsonObject)?.let(::saved) }, theirs) { it.entryId }

    private fun <T> mergeList(isFirst: Boolean, mine: List<T>, mineAt: Long, other: List<T>, envelope: JsonObject?, id: (T) -> String): Pair<List<T>, Long> {
        val otherAt = envelope?.ms("updatedAt") ?: 0L
        return when {
            isFirst && mine.isNotEmpty() -> {
                val combined = (mine + other).distinctBy(id)
                combined to if (combined.size == other.size) otherAt else maxOf(mineAt, otherAt) + 1_000L
            }
            otherAt > mineAt || isFirst && other.isNotEmpty() -> other to otherAt
            else -> mine to mineAt
        }
    }

    private fun hasOwnPin(settings: AppSettings) = settings.parentalPin.isNotEmpty() && settings.parentalPin != AppSettings.DEFAULT_PARENTAL_PIN

    /** No PIN, or the four zeros that unlock Kids mode here. The first sync must not swap a real PIN for one of these. */
    private fun isWeakPin(pin: String?) = pin.isNullOrEmpty() || pin == AppSettings.DEFAULT_PARENTAL_PIN

    private fun applySettings(local: AppSettings, shared: JsonObject, isFirst: Boolean): AppSettings = local.copy(
        appLanguage = shared.string("appLanguage") ?: local.appLanguage,
        theme = shared.string("accentTheme")?.let { id -> OzAccentTheme.entries.firstOrNull { it.name.equals(id, ignoreCase = true) } } ?: local.theme,
        startScreen = shared.string("startScreen")?.takeIf { it in AppSettings.START_SCREENS } ?: local.startScreen,
        defaultCategorySortAlpha = shared["defaultSortAlphabetically"]?.asBoolean() ?: local.defaultCategorySortAlpha,
        preferredAudioLanguage = shared.string("preferredAudioLanguage") ?: local.preferredAudioLanguage,
        preferredSubtitleLanguage = shared.string("preferredSubtitleLanguage") ?: local.preferredSubtitleLanguage,
        subtitleSize = shared.string("subtitleSize")?.takeIf { it in setOf("small", "medium", "large") } ?: local.subtitleSize,
        subtitleColor = shared.string("subtitleColor") ?: local.subtitleColor,
        subtitleBackground = (shared["subtitleBackgroundOpacity"] as? JsonPrimitive)?.intOrNull?.coerceIn(0, 255) ?: local.subtitleBackground,
        autoPlayNextEpisode = shared["autoPlayNextEpisode"]?.asBoolean() ?: local.autoPlayNextEpisode,
        showDiscover = shared["showSmartRecommendations"]?.asBoolean() ?: local.showDiscover,
        parentalPin = if (isFirst && hasOwnPin(local) && isWeakPin(shared.string("parentalPIN"))) local.parentalPin else when (val pin = shared.string("parentalPIN")) {
            null -> local.parentalPin
            "" -> AppSettings.DEFAULT_PARENTAL_PIN
            else -> pin.takeIf { it.length == 4 && it.all(Char::isDigit) } ?: local.parentalPin
        }
    )

    // --- Reading ---

    private fun history(json: JsonObject): WatchHistoryEntry? {
        val section = section(json.string("section")) ?: return null
        val item = json.obj("item")?.let(::item) ?: return null
        return WatchHistoryEntry(
            entryId = item.entryId(section),
            section = section,
            item = item,
            positionMs = seconds(json["positionSeconds"]),
            durationMs = seconds(json["durationSeconds"]),
            updatedAtMs = json.ms("watchedAt"),
            seasonNumber = json.string("seasonNumber")?.toIntOrNull(),
            completedEpisodeIds = json.array("completedEpisodeIDs").mapNotNullTo(HashSet()) { it.asString() },
            episode = json.obj("episode")?.let(::item),
            hiddenFromContinueWatching = json["hiddenFromContinueWatching"]?.asBoolean() ?: false,
            episodePositionsMs = json.obj("episodePositions").orEmpty().mapValues { seconds(it.value) },
            episodeWatchedAtMs = json.dates("episodeWatchedDates"),
            episodeUnwatchedAtMs = json.dates("episodeWatchedTombstones"),
            manuallyMarkedWatched = json["manuallyMarkedWatched"]?.asBoolean() ?: false,
            markedWatchedEpisodeIds = (json["markedWatchedEpisodeIDs"] as? JsonArray)?.mapNotNullTo(HashSet()) { it.asString() },
            removedAtEpisodeCount = (json["removedAtEpisodeCount"] as? JsonPrimitive)?.intOrNull,
            queuedAtMs = json["queuedAt"]?.asDouble()?.let(::fromApple),
            isQueuedNextEpisode = json["isQueuedNextEpisode"]?.asBoolean() ?: false
        )
    }

    private fun item(json: JsonObject): StreamItem? {
        val id = json.string("stream_id") ?: json.string("id") ?: return null
        return StreamItem(
            id = id,
            name = json.string("name") ?: "Untitled",
            streamId = json.string("stream_id"),
            categoryId = json.string("category_id"),
            containerExtension = json.string("container_extension"),
            episodeNumber = json.string("episode_num")?.toIntOrNull(),
            directSource = json.string("direct_source"),
            artwork = json.string("stream_icon"),
            backdrop = json.string("backdrop_path"),
            rating = json["rating"]?.asDouble(),
            addedTimestamp = json.string("added")?.toLongOrNull(),
            releaseYear = json.string("year")?.toIntOrNull(),
            genreText = json.string("genre"),
            epgChannelId = json.string("epg_channel_id"),
            tvArchive = json["tv_archive"]?.asBoolean() ?: false,
            tvArchiveDays = json.string("tv_archive_duration")?.toIntOrNull(),
            catchupSource = json.string("catchup_source")
        )
    }

    private fun saved(json: JsonObject): SavedItemEntry? {
        val section = section(json.string("section")) ?: return null
        val item = json.obj("item")?.let(::item) ?: return null
        return SavedItemEntry(item.entryId(section), section, item, json.ms("addedAt"))
    }

    private fun channelList(json: JsonObject): ChannelList? {
        return ChannelList(
            json.string("id") ?: return null, json.string("name") ?: return null, json.array("channelIDs").mapNotNull { it.asString() }, json.ms("updatedAt")
        )
    }

    private fun alert(json: JsonObject): NewEpisodeAlert? {
        return NewEpisodeAlert(
            seriesId = json.string("seriesID") ?: return null,
            seriesName = json.string("seriesName").orEmpty(),
            knownEpisodeCount = (json["knownEpisodeCount"] as? JsonPrimitive)?.intOrNull ?: return null,
            latestEpisodeCount = (json["latestEpisodeCount"] as? JsonPrimitive)?.intOrNull ?: return null,
            detectedAtMs = json.ms("detectedAt"),
            episodeId = json.string("episodeID")
        )
    }

    private fun profile(json: JsonObject): UserProfile? {
        val id = json.string("id") ?: return null
        return UserProfile(
            id = when (id) {
                APPLE_MAIN_PROFILE -> MAIN_PROFILE
                APPLE_KIDS_PROFILE -> KIDS_PROFILE
                else -> id
            },
            name = json.string("name") ?: return null,
            isKids = json["isKids"]?.asBoolean() ?: true,
            avatarSymbol = json.string("avatarSymbol"),
            accentTheme = json.string("accentTheme"),
            maxRating = json.string("maxRating")
        )
    }

    private fun appleProfileId(id: String): String = when (id) {
        MAIN_PROFILE -> APPLE_MAIN_PROFILE
        KIDS_PROFILE -> APPLE_KIDS_PROFILE
        else -> id
    }

    // --- Value helpers ---

    private fun sectionName(section: LibrarySection) = section.name.lowercase().replaceFirstChar { it.uppercase() }
    private fun section(name: String?) = LibrarySection.entries.firstOrNull { it.name.equals(name, ignoreCase = true) }
    private fun appleEntryId(id: String) = LibrarySection.entries.fold(id) { text, s -> if (text.startsWith("${s.name}-")) sectionName(s) + text.removePrefix(s.name) else text }
    private fun localEntryId(id: String) = LibrarySection.entries.fold(id) { text, s -> if (text.startsWith("${sectionName(s)}-")) s.name + text.removePrefix(sectionName(s)) else text }

    private fun date(ms: Long): JsonPrimitive = JsonPrimitive(if (ms <= 0L) DISTANT_PAST else ms / 1000.0 - APPLE_EPOCH_SECONDS)
    private fun fromApple(seconds: Double): Long = Math.round((seconds + APPLE_EPOCH_SECONDS) * 1000.0).coerceAtLeast(0L)
    private fun seconds(element: JsonElement?): Long = Math.round((element?.asDouble() ?: 0.0) * 1000.0).coerceAtLeast(0L)
    private fun dates(map: Map<String, Long>) = JsonObject(map.mapValues { date(it.value) })
    private fun strings(values: Collection<String>) = JsonArray(values.map(::JsonPrimitive))
    private fun envelope(updatedAtMs: Long, value: JsonElement) = buildJsonObject {
        put("updatedAt", date(updatedAtMs))
        put("value", value)
    }

    private fun JsonObject.obj(key: String) = this[key] as? JsonObject
    private fun JsonObject.array(key: String): List<JsonElement> = (this[key] as? JsonArray).orEmpty()
    private fun JsonObject.string(key: String) = this[key]?.asString()
    private fun JsonObject.ms(key: String): Long = this[key]?.asDouble()?.let(::fromApple) ?: 0L
    private fun JsonObject.dates(key: String): Map<String, Long> =
        obj(key).orEmpty().mapNotNull { (id, at) -> at.asDouble()?.let { id to fromApple(it) } }.toMap()
    private fun JsonElement.asString() = (this as? JsonPrimitive)?.contentOrNull
    private fun JsonElement.asDouble() = (this as? JsonPrimitive)?.doubleOrNull?.takeIf { it.isFinite() }
    private fun JsonElement.asBoolean() = (this as? JsonPrimitive)?.let { it.booleanOrNull ?: it.longOrNull?.let { n -> n > 0 } }
    private fun JsonObject?.orEmpty(): Map<String, JsonElement> = this ?: emptyMap()
}

/** [key] identifies the provider account and is no secret; [secret] is only known to devices with the same sign-in. */
class SyncAccount(val key: String, val secret: ByteArray)

/** Encrypts sync data for devices with the same provider sign-in. Must match the Apple apps' `OzSyncSeal`. */
object SyncSeal {
    private const val NONCE_BYTES = 12
    private const val TAG_BITS = 128

    /** HKDF-SHA256 without salt, one 32-byte block. */
    fun key(signIn: String): ByteArray {
        fun hmac(key: ByteArray, data: ByteArray) = Mac.getInstance("HmacSHA256").run { init(SecretKeySpec(key, algorithm)); doFinal(data) }
        return hmac(hmac(ByteArray(32), signIn.toByteArray()), "OzOTV sync v1".toByteArray() + 1)
    }

    fun seal(bundle: JsonObject, secret: ByteArray): String? {
        val frame = SyncFrame.encode(bundle) ?: return null
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, SecretKeySpec(secret, "AES")) }
        return Base64.getEncoder().encodeToString(cipher.iv + cipher.doFinal(frame))
    }

    /** Returns null when [sealed] was made with another sign-in or was changed on the way. */
    fun open(sealed: String, secret: ByteArray): JsonObject? {
        val frame = try {
            val bytes = Base64.getDecoder().decode(sealed)
            if (bytes.size <= NONCE_BYTES) return null
            Cipher.getInstance("AES/GCM/NoPadding").run {
                init(Cipher.DECRYPT_MODE, SecretKeySpec(secret, "AES"), GCMParameterSpec(TAG_BITS, bytes, 0, NONCE_BYTES))
                doFinal(bytes, NONCE_BYTES, bytes.size - NONCE_BYTES)
            }
        } catch (_: IllegalArgumentException) {
            return null
        } catch (_: GeneralSecurityException) {
            return null
        }
        if (SyncFrame.bodyLength(frame) != frame.size - SyncFrame.HEADER_BYTES) return null
        return SyncFrame.decodeBody(frame.copyOfRange(SyncFrame.HEADER_BYTES, frame.size))
    }
}

/** "OZSF", a 4-byte big-endian length, then raw deflate data (Apple's `.zlib` has no zlib header). */
object SyncFrame {
    private val MAGIC = "OZSF".toByteArray()
    const val HEADER_BYTES = 8
    const val MAX_FRAME_BYTES = 4 * 1024 * 1024
    private const val MAX_JSON_BYTES = 16 * 1024 * 1024

    fun encode(message: JsonObject): ByteArray? {
        val raw = message.toString().toByteArray()
        if (raw.size > MAX_JSON_BYTES) return null
        val deflater = Deflater(Deflater.DEFAULT_COMPRESSION, true)
        val body = ByteArrayOutputStream(raw.size / 4 + 64)
        try {
            deflater.setInput(raw)
            deflater.finish()
            val chunk = ByteArray(16 * 1024)
            while (!deflater.finished()) body.write(chunk, 0, deflater.deflate(chunk))
        } finally {
            deflater.end()
        }
        if (body.size() > MAX_FRAME_BYTES) return null
        return ByteBuffer.allocate(HEADER_BYTES + body.size()).put(MAGIC).putInt(body.size()).put(body.toByteArray()).array()
    }

    /** Body length declared by an 8-byte [header], or null if it isn't a valid frame. */
    fun bodyLength(header: ByteArray): Int? {
        if (header.size < HEADER_BYTES || !header.copyOf(4).contentEquals(MAGIC)) return null
        return ByteBuffer.wrap(header, 4, 4).int.takeIf { it in 1..MAX_FRAME_BYTES }
    }

    /** Returns null for damaged data or anything that would expand past the size limit. */
    fun decodeBody(body: ByteArray): JsonObject? {
        val inflater = Inflater(true)
        val out = ByteArrayOutputStream()
        try {
            // Raw deflate needs one extra byte after the data.
            inflater.setInput(body + 0)
            val chunk = ByteArray(64 * 1024)
            while (!inflater.finished()) {
                val count = inflater.inflate(chunk)
                if (count == 0 && (inflater.needsInput() || inflater.needsDictionary())) return null
                if (out.size() + count > MAX_JSON_BYTES) return null
                out.write(chunk, 0, count)
            }
        } catch (_: java.util.zip.DataFormatException) {
            return null
        } finally {
            inflater.end()
        }
        return runCatching { Json.parseToJsonElement(out.toString("UTF-8")) as? JsonObject }.getOrNull()
    }
}
