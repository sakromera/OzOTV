package com.ozotv.byd

import com.ozotv.byd.data.M3UParser
import com.ozotv.byd.model.AppSettings
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.ProfileDataBundle
import com.ozotv.byd.model.ProviderProfile
import com.ozotv.byd.model.ProviderSourceType
import com.ozotv.byd.model.SavedItemEntry
import com.ozotv.byd.model.StreamItem
import com.ozotv.byd.model.UserProfile
import com.ozotv.byd.model.WatchHistory
import com.ozotv.byd.sync.SyncBundle
import com.ozotv.byd.sync.SyncFrame
import com.ozotv.byd.sync.SyncSeal
import com.ozotv.byd.sync.SyncState
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class SyncBundleTest {
    private val t0 = 1_790_000_000_000L
    private val provider = ProviderProfile("p", "Home", ProviderSourceType.XTREAM, server = "http://TV.example.com:8080", username = "Alice", password = "x")
    private val account = SyncBundle.accounts(provider).first()
    private val key = account.key
    private val show = StreamItem(id = "55", name = "Show", streamId = "55", categoryId = "9", artwork = "https://img.example.com/a.jpg", rating = 8.5)
    private val e1 = StreamItem(id = "551", name = "One", streamId = "551", episodeNumber = 1, containerExtension = "mkv")
    private val e2 = StreamItem(id = "552", name = "Two", streamId = "552", episodeNumber = 2, containerExtension = "mkv")
    private val movie = StreamItem(id = "77", name = "Movie", streamId = "77")
    private val main = UserProfile("profile-main", "Driver")

    private fun message(bundle: JsonObject) =
        SyncFrame.encode(JsonObject(mapOf("kind" to JsonPrimitive("syncExchange"), "sealedSync" to JsonPrimitive(SyncSeal.seal(bundle, account.secret)!!))))!!

    private fun favourite(item: StreamItem) = SavedItemEntry(item.entryId(LibrarySection.MOVIES), LibrarySection.MOVIES, item, t0)

    private fun state(data: ProfileDataBundle, settings: AppSettings = AppSettings(), settingsAt: Long = 0L) =
        SyncState(listOf(main, UserProfile("profile-kids", "Kids Lounge", isKids = true)), 0L, mapOf(main.id to data), settings, settingsAt)

    private fun watching(): ProfileDataBundle {
        var history = WatchHistory.recordStart(emptyList(), LibrarySection.SERIES, show, e1, 1, t0)
        history = WatchHistory.updateProgress(history, "SERIES-55", "551", 2_600_000L, 2_700_000L, e2, 1, t0 + 60_000L)
        history = WatchHistory.recordStart(history, LibrarySection.MOVIES, movie, nowMs = t0 + 120_000L)
        history = WatchHistory.updateProgress(history, "MOVIES-77", "77", 900_000L, 5_400_000L, nowMs = t0 + 180_000L)
        return ProfileDataBundle(
            watchHistory = history, favourites = listOf(favourite(movie)), favouritesUpdatedAtMs = t0,
            recentChannelsMs = mapOf("3" to t0), watchedIds = setOf("MOVIES-12")
        )
    }

    @Test
    fun matchesTheAppleAccountKey() {
        // SHA-256 of "xtream|http://tv.example.com:8080|alice", first 16 bytes.
        val expected = java.security.MessageDigest.getInstance("SHA-256").digest("xtream|http://tv.example.com:8080|alice".toByteArray())
        assertEquals(expected.take(16).joinToString("") { "%02x".format(it) }, key)
        val slash = SyncBundle.accounts(provider.copy(server = "http://tv.example.com:8080/")).map { it.key }
        assertTrue(key in slash)
        assertTrue(SyncBundle.accounts(ProviderProfile("d", "Demo", ProviderSourceType.DEMO)).isEmpty())
    }

    @Test
    fun roundTripsThroughAFrame() {
        val original = state(watching())
        val json = SyncBundle.encode(original, key, "device", "Car", t0)
        val frame = SyncFrame.encode(json)!!
        val length = SyncFrame.bodyLength(frame.copyOf(SyncFrame.HEADER_BYTES))
        assertEquals(frame.size - SyncFrame.HEADER_BYTES, length)
        assertEquals(json, SyncFrame.decodeBody(frame.copyOfRange(SyncFrame.HEADER_BYTES, frame.size)))
        assertNull(SyncFrame.decodeBody(byteArrayOf(1, 2, 3)))
        assertNull(SyncFrame.bodyLength("OZSF\u007f\u0000\u0000\u0000".toByteArray()))

        val received = SyncBundle.merge(state(ProfileDataBundle()), json, key)!!.profileData.getValue(main.id)
        assertEquals(original.profileData.getValue(main.id).watchHistory, received.watchHistory)
        assertEquals(listOf("MOVIES-77"), received.favourites.map { it.entryId })
        assertEquals(listOf("3"), received.recentChannelIds)
        assertTrue("MOVIES-12" in received.watchedIds)
        // Read by scripts/check_sync_with_apple.sh.
        System.getenv("OZOTV_SYNC_OUT")?.let {
            File(it).writeBytes(message(json))
        }
    }

    /** SyncInterop.swift checks the same playlist and IDs against the Swift parser. */
    @Test
    fun usesTheAppleIDsForPlaylists() {
        val playlist = "#EXTM3U\n#EXTINF:-1 group-title=\"News é\",One\nhttp://x/1.ts\n#EXTINF:-1 group-title=\"VOD\",Film\nhttp://x/2.mp4\n"
        val parsed = M3UParser.parse(playlist)
        assertEquals(
            listOf("m3u-1-db87b49a66d271f2", "m3u-Live-2ed651486569b650", "m3u-2-e377d14b50e5077f", "m3u-Movies-841cf551695969cc"),
            listOf(parsed.live[0].id, parsed.liveCategories[0].id, parsed.movies[0].id, parsed.movieCategories[0].id)
        )
    }

    @Test
    fun onlySharedSettingsCountAsSharedChanges() {
        val settings = AppSettings()
        assertEquals(SyncBundle.sharedFields(settings), SyncBundle.sharedFields(settings.copy(downloadOnMobileData = true, liveBufferMs = 3_000)))
        assertFalse(SyncBundle.sharedFields(settings) == SyncBundle.sharedFields(settings.copy(subtitleColor = "yellow")))
    }

    @Test
    fun aPinFromBeforeSyncExistedReachesADeviceWithUntouchedSettings() {
        val phone = state(ProfileDataBundle()).copy(sharedSettings = JsonObject(emptyMap()))
        val first = SyncBundle.merge(state(ProfileDataBundle(), AppSettings(parentalPin = "4821")), SyncBundle.encode(phone, key, "phone", "Phone", t0), key)!!
        assertEquals("4821", first.settings.parentalPin)
        assertEquals("4821", SyncBundle.merge(phone, SyncBundle.encode(first, key, "car", "Car", t0), key)!!.settings.parentalPin)
        // Settings only ever changed here aren't replaced by untouched ones.
        val arabic = state(ProfileDataBundle(), AppSettings(appLanguage = "ar"), t0)
        assertEquals("ar", SyncBundle.merge(arabic, SyncBundle.encode(phone, key, "phone", "Phone", t0), key)!!.settings.appLanguage)
    }

    @Test
    fun aPinSurvivesASecondDeviceWithNewerSettings() {
        fun device(id: String, changedAt: Long) =
            SyncBundle.encode(state(ProfileDataBundle(), settingsAt = changedAt).copy(sharedSettings = JsonObject(emptyMap())), key, id, id, t0)
        val day = 86_400_000L
        val withPhone = SyncBundle.merge(state(ProfileDataBundle(), AppSettings(parentalPin = "4821")), device("phone", t0 - 10 * day), key, t0)!!
        assertEquals("4821", SyncBundle.merge(withPhone, device("tv", t0 - day), key, t0)!!.settings.parentalPin)
        // Also when the first device's settings were never changed, or its PIN is four zeros.
        val own = state(ProfileDataBundle(), AppSettings(parentalPin = "4821"), t0 - 5 * day)
        val zeros = device("phone", t0 - 10 * day).let { it + ("sharedSettings" to JsonObject(it.getValue("sharedSettings").jsonObject + ("parentalPIN" to JsonPrimitive("0000")))) }
        for (first in listOf(device("phone", 0L), JsonObject(zeros))) {
            val merged = SyncBundle.merge(own, first, key, t0)!!
            assertEquals("4821", SyncBundle.merge(merged, device("tv", t0 - day), key, t0)!!.settings.parentalPin)
        }
        // Removing the PIN on another device afterwards does count.
        assertEquals(AppSettings.DEFAULT_PARENTAL_PIN, SyncBundle.merge(withPhone, device("tv", t0 + day), key, t0 + day)!!.settings.parentalPin)
    }

    @Test
    fun anApplePinOfFourZerosIsNotRemoved() {
        val sent = SyncBundle.encode(state(ProfileDataBundle(), settingsAt = t0).copy(sharedSettings = JsonObject(emptyMap())), key, "phone", "Phone", t0)
        val shared = JsonObject(sent.getValue("sharedSettings").jsonObject + ("parentalPIN" to JsonPrimitive("0000")))
        val merged = SyncBundle.merge(state(ProfileDataBundle()), JsonObject(sent + ("sharedSettings" to shared)), key)!!
        assertEquals(t0, merged.settingsUpdatedAtMs)
        fun pin(state: SyncState) = SyncBundle.encode(state, key, "car", "Car", t0).getValue("sharedSettings").jsonObject.getValue("parentalPIN").jsonPrimitive.content
        assertEquals("0000", pin(merged))
        assertEquals("0000", pin(merged.copy(settings = merged.settings.copy(subtitleSize = "large"), settingsUpdatedAtMs = t0 + 1_000L)))
        assertEquals("", pin(merged.copy(settings = merged.settings.copy(parentalPin = ""))))
    }

    @Test
    fun aPinSetBeforeTheFirstSyncIsSharedAndKept() {
        val tv = state(ProfileDataBundle(), AppSettings(startScreen = "lastChannel"), t0).copy(sharedSettings = JsonObject(emptyMap()))
        val first = SyncBundle.merge(state(ProfileDataBundle(), AppSettings(parentalPin = "4821"), t0 - 1_000L), SyncBundle.encode(tv, key, "tv", "TV", t0), key, t0)!!
        assertEquals("4821", first.settings.parentalPin)
        assertEquals("lastChannel", first.settings.startScreen)
        val onTv = SyncBundle.merge(tv, SyncBundle.encode(first, key, "car", "Car", t0), key)!!
        assertEquals("4821", onTv.settings.parentalPin)
        assertEquals("lastChannel", onTv.settings.startScreen)
        val changed = onTv.copy(settings = onTv.settings.copy(subtitleSize = "large"), settingsUpdatedAtMs = t0 + 60_000L)
        assertEquals("4821", SyncBundle.merge(first, SyncBundle.encode(changed, key, "tv", "TV", t0), key)!!.settings.parentalPin)
    }

    @Test
    fun deletedProfilesStayDeletedAfterALaterEdit() {
        val sara = UserProfile("sara", "Sara")
        val other = state(ProfileDataBundle()).copy(profiles = listOf(main, sara), profilesUpdatedAtMs = t0)
        val deleted = SyncBundle.recordingDeletion(JsonObject(emptyMap()), "sara", t0 + 1_000L)
        val profiles = listOf(main, UserProfile("omar", "Omar"))
        val edited = state(ProfileDataBundle()).copy(
            profiles = profiles, profilesUpdatedAtMs = t0 + 9_000L, deletedProfiles = SyncBundle.refreshingDeletions(deleted, profiles, t0 + 9_000L)
        )
        val merged = SyncBundle.merge(other, SyncBundle.encode(edited, key, "car", "Car", t0), key)!!
        assertEquals(listOf("profile-main", "omar"), merged.profiles.map { it.id })
    }

    @Test
    fun onlyTheSameSignInOpensAMessage() {
        val json = SyncBundle.encode(state(watching(), AppSettings(parentalPin = "4821")), key, "device", "Car", t0)
        val sealed = SyncSeal.seal(json, account.secret)!!
        assertEquals(json, SyncSeal.open(sealed, account.secret))
        assertFalse(sealed == SyncSeal.seal(json, account.secret))
        for (other in listOf(provider.copy(password = "y"), provider.copy(username = "Bob"), provider.copy(server = "http://other:80"))) {
            assertTrue(SyncBundle.accounts(other).all { SyncSeal.open(sealed, it.secret) == null })
        }
        val changed = sealed.replaceRange(40, 41, if (sealed[40] == 'A') "B" else "A")
        for (bad in listOf(changed, "", "AAAA", "not base64!")) assertNull(SyncSeal.open(bad, account.secret))
    }

    @Test
    fun neverMergesAnotherAccount() {
        val json = SyncBundle.encode(state(watching()), "someone-else", "device", "TV", t0)
        assertNull(SyncBundle.merge(state(ProfileDataBundle()), json, key))
    }

    @Test
    fun firstSyncCombinesListsAndLaterOnesFollowTheNewestChange() {
        val other = StreamItem(id = "88", name = "Other", streamId = "88")
        val theirs = SyncBundle.encode(
            state(ProfileDataBundle(favourites = listOf(favourite(other)), favouritesUpdatedAtMs = t0, hiddenCategories = setOf("LIVE-2"), hiddenCategoriesUpdatedAtMs = t0)),
            key, "tv", "TV", t0
        )
        fun merged(mine: ProfileDataBundle) = SyncBundle.merge(state(mine), theirs, key)!!.profileData.getValue(main.id)
        fun favourites(mine: ProfileDataBundle) = merged(mine).favourites.map { it.item.id }
        val mine = ProfileDataBundle(favourites = listOf(favourite(movie)), hiddenCategories = setOf("LIVE-1"))
        for (editedAt in listOf(0L, t0 - 1, t0 + 1)) {
            val first = merged(mine.copy(favouritesUpdatedAtMs = editedAt, hiddenCategoriesUpdatedAtMs = editedAt))
            assertEquals(listOf("77", "88"), first.favourites.map { it.item.id })
            assertEquals(setOf("LIVE-1", "LIVE-2"), first.hiddenCategories)
            assertTrue(first.favouritesUpdatedAtMs > maxOf(editedAt, t0) && first.isSyncedProfile)
        }
        assertEquals(listOf("88"), favourites(ProfileDataBundle()))
        val synced = mine.copy(isSyncedProfile = true)
        assertEquals(listOf("88"), favourites(synced.copy(favouritesUpdatedAtMs = t0 - 1)))
        assertEquals(listOf("77"), favourites(synced.copy(favouritesUpdatedAtMs = t0 + 1)))
    }

    @Test
    fun greetingCarriesNothingPrivate() {
        val greeting = SyncBundle.greeting(key, "device", "Car", t0)
        assertTrue(greeting.getValue("profileData").jsonObject.isEmpty())
        assertEquals("", greeting.getValue("sharedSettings").jsonObject.getValue("parentalPIN").jsonPrimitive.content)
        System.getenv("OZOTV_SYNC_OUT")?.let {
            File("$it.greeting").writeBytes(message(greeting))
        }
    }

    @Test
    fun keepsSettingsThisAppDoesNotHaveAndNeverResetsThem() {
        val first = SyncBundle.encode(state(ProfileDataBundle(), settingsAt = t0), key, "car", "Car", t0)
        assertTrue(first.getValue("sharedSettings").jsonObject.getValue("updatedAt").jsonPrimitive.content.toDouble() < 0.0)
        assertEquals("An unused Kids profile stays on this device", setOf("default"), first.getValue("profileData").jsonObject.keys)

        val shared = JsonObject(first.getValue("sharedSettings").jsonObject + mapOf(
            "updatedAt" to JsonPrimitive(t0 / 1000.0 - 978_307_200.0), "subtitleColor" to JsonPrimitive("yellow"),
            "appLanguage" to JsonPrimitive("ar"), "parentalPIN" to JsonPrimitive("4821")
        ))
        val merged = SyncBundle.merge(state(ProfileDataBundle()), JsonObject(first + ("sharedSettings" to shared)), key)!!
        assertEquals("ar", merged.settings.appLanguage)
        assertEquals("4821", merged.settings.parentalPin)
        val changed = merged.copy(settings = merged.settings.copy(appLanguage = "fr"), settingsUpdatedAtMs = t0 + 5_000L)
        val sent = SyncBundle.encode(changed, key, "car", "Car", t0).getValue("sharedSettings").jsonObject
        assertEquals("yellow", sent.getValue("subtitleColor").jsonPrimitive.content)
        assertEquals("fr", sent.getValue("appLanguage").jsonPrimitive.content)
        assertEquals("4821", sent.getValue("parentalPIN").jsonPrimitive.content)
    }

    @Test
    fun readsABundleWrittenByTheAppleApps() {
        val stream = javaClass.getResourceAsStream("/apple_sync_bundle.bin")
        assertNotNull("Run OzOTVAndroid/scripts/check_sync_with_apple.sh to create it", stream)
        val frame = stream!!.readBytes()
        val sealed = SyncFrame.decodeBody(frame.copyOfRange(SyncFrame.HEADER_BYTES, frame.size))!!.getValue("sealedSync").jsonPrimitive.content
        val json = SyncSeal.open(sealed, account.secret)!!
        val merged = SyncBundle.merge(state(ProfileDataBundle()), json, key)!!
        val data = merged.profileData.getValue(main.id)
        val entry = data.watchHistory.first { it.entryId == "SERIES-55" }
        assertEquals("552", entry.episode?.id)
        assertEquals(1, entry.seasonNumber)
        assertTrue(entry.isEpisodeWatched("551") && entry.isContinueWatchingCandidate && !entry.isEpisodeWatched("552"))
        assertEquals(900_000L, data.watchHistory.first { it.entryId == "MOVIES-77" }.resumeMs("77"))
        assertEquals(listOf("MOVIES-77"), data.favourites.map { it.entryId })
        assertEquals("552", data.newEpisodeAlerts.single().episodeId)
        assertTrue("SERIES-90" in data.watchedIds && "SERIES-91" in data.historyDeletedAtMs)
        assertEquals(listOf("4", "3"), data.recentChannelIds)
        assertEquals("yellow", merged.sharedSettings!!.getValue("subtitleColor").jsonPrimitive.content)
        assertEquals("tr", merged.settings.appLanguage)
        assertEquals(listOf("Main", "Kids Lounge", "Sara"), merged.profiles.map { it.name })
        assertFalse(merged.profiles.first().isKids)
    }
}
