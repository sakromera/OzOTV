package com.ozotv.byd

import com.ozotv.byd.data.DemoCatalog
import com.ozotv.byd.data.PhonePairingServer
import com.ozotv.byd.model.AppSettings
import com.ozotv.byd.model.ProviderProfile
import com.ozotv.byd.model.ProviderSourceType
import com.ozotv.byd.model.VehicleGear
import com.ozotv.byd.model.VehiclePlaybackMode
import com.ozotv.byd.state.OzOTVUiState
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PairingAndDemoTest {

    @Test
    fun parsesPhonePairingXtreamAndM3UForms() {
        val xtream = PhonePairingServer.parseFormBody(
            "mode=xtream&name=My+BYD+IPTV&server=tv.example.com%3A8080&username=driver&password=pass123"
        )
        assertNotNull(xtream)
        assertEquals(ProviderSourceType.XTREAM, xtream!!.sourceType)
        assertEquals("My BYD IPTV", xtream.name)
        assertEquals("http://tv.example.com:8080", xtream.server)
        assertTrue(xtream.isValid)

        val m3u = PhonePairingServer.parseFormBody(
            "mode=m3u&name=RoadTrip&m3u_url=https%3A%2F%2Fexample.com%2Flist.m3u8"
        )
        assertNotNull(m3u)
        assertEquals(ProviderSourceType.M3U, m3u!!.sourceType)
        assertEquals("https://example.com/list.m3u8", m3u.m3uUrl)
        assertTrue(m3u.isValid)
    }

    @Test
    fun migratesManualAndPairedDuplicatesWithoutChangingActiveSelection() {
        val manual = ProviderProfile("manual", "Home", ProviderSourceType.XTREAM, "https://example.com", "viewer", "pass")
        val paired = PhonePairingServer.parseFormBody(
            "mode=xtream&name=Home&server=+HTTPS%3A%2F%2FEXAMPLE.com%3A443%2F+&username=+viewer+&password=pass"
        )!!
        val other = manual.copy(id = "other-login", username = "Viewer")
        val http = manual.copy(id = "http-only", server = "http://example.com")
        assertEquals(listOf(paired, other, http), ProviderProfile.migrateSaved(listOf(manual, paired, other, http), paired.id))
        assertNotNull(ProviderProfile.saveError(paired, null, listOf(manual)))
        assertEquals(null, ProviderProfile.saveError(other, null, listOf(manual)))
    }

    @Test
    fun validatesEditsAndKeepsCaseSensitivePlaylistsDistinct() {
        val original = ProviderProfile("saved", "Home", ProviderSourceType.M3U, m3uUrl = "https://example.com/Playlist.m3u?key=A")
        val other = original.copy(id = "other", m3uUrl = "https://example.com/playlist.m3u?key=A")
        assertEquals(listOf(original, other), ProviderProfile.migrateSaved(listOf(original, other), null))
        val malformed = original.copy(m3uUrl = "https://")
        assertNotNull(ProviderProfile.saveError(malformed, original, listOf(original)))
        assertNotNull(ProviderProfile.saveError(other, original, listOf(original, other)))
        assertEquals(null, ProviderProfile.saveError(other.copy(m3uUrl = "https://example.com/new.m3u"), original, listOf(original, other)))
    }

    @Test
    fun escapesHtmlInPairingDisplayName() {
        assertEquals(
            "&lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt; &amp; &#39;ok&#39;",
            PhonePairingServer.escapeHtml("<script>alert(\"x\")</script> & 'ok'")
        )
    }

    @Test
    fun demoCatalogAndKidsFilterWorkOutOfTheBox() {
        assertTrue(DemoCatalog.liveItems.isNotEmpty())
        assertTrue(DemoCatalog.movieItems.isNotEmpty())
        assertTrue(DemoCatalog.seriesItems.isNotEmpty())
        assertNotNull(DemoCatalog.seriesDetails("demo-series-blender"))
        assertTrue(OzOTVUiState.isAdultOrMatureCategory("Adults 18+ VIP"))
        assertFalse(OzOTVUiState.isAdultOrMatureCategory("Open Cinema"))
    }

    @Test
    fun carModeAutoDetectsAndRespectsUserOverride() {
        val phoneDefault = OzOTVUiState(isCarHardware = false, settings = AppSettings(carModeEnabled = null))
        assertFalse(phoneDefault.isCarModeEffective)

        val carDefault = OzOTVUiState(isCarHardware = true, settings = AppSettings(carModeEnabled = null))
        assertTrue(carDefault.isCarModeEffective)

        val phoneForcedCar = OzOTVUiState(isCarHardware = false, settings = AppSettings(carModeEnabled = true))
        assertTrue(phoneForcedCar.isCarModeEffective)

        val carForcedOff = OzOTVUiState(isCarHardware = true, settings = AppSettings(carModeEnabled = false))
        assertFalse(carForcedOff.isCarModeEffective)
    }

    @Test
    fun kidsNeverSeeUnsafeTitlesFromSyncedLists() {
        val category = com.ozotv.byd.model.ProviderCategory("1", "Cartoons")
        fun movie(id: String, name: String, categoryId: String) = com.ozotv.byd.model.StreamItem(id = id, name = name, categoryId = categoryId)
        val movies = listOf(movie("1", "Fun", "1"), movie("2", "XXX Night", "1"), movie("3", "Elsewhere", "9"))
        val section = com.ozotv.byd.model.LibrarySection.MOVIES
        val adult = OzOTVUiState(
            categories = mapOf(section to listOf(category)),
            profileData = com.ozotv.byd.model.ProfileDataBundle(
                favourites = movies.map { com.ozotv.byd.model.SavedItemEntry(it.entryId(section), section, it) },
                watchHistory = movies.fold(emptyList<com.ozotv.byd.model.WatchHistoryEntry>()) { all, item -> com.ozotv.byd.model.WatchHistory.recordStart(all, section, item) }
                    .map { it.copy(positionMs = 60_000L, durationMs = 600_000L) }
            )
        )
        val kids = adult.copy(activeProfile = com.ozotv.byd.model.UserProfile("k", "Kid", isKids = true))
        assertEquals(3, adult.visibleFavourites.size)
        assertEquals(listOf("1"), kids.visibleFavourites.map { it.item.id })
        assertEquals("1", kids.upNext().current?.item?.id)
        assertTrue(kids.upNext().others.isEmpty())
    }

    @Test
    fun videoRequiresVerifiedParkAndDriveAudioCanBeTurnedOff() {
        val car = OzOTVUiState(isCarHardware = true, parkedConfirmed = true, settings = AppSettings(carModeEnabled = false))
        assertEquals(VehiclePlaybackMode.AUDIO_ONLY, car.vehiclePlaybackMode)

        val parked = car.copy(vehicleGear = VehicleGear.fromDiLink5(1))
        assertEquals(VehiclePlaybackMode.VIDEO, parked.vehiclePlaybackMode)
        val drive = parked.copy(vehicleGear = VehicleGear.fromDiLink5(4))
        assertEquals(VehicleGear.PARK, VehicleGear.fromAssist("P"))
        for (gear in listOf("R", "N", "D")) assertEquals(VehicleGear.NOT_PARKED, VehicleGear.fromAssist(gear))
        for (gear in listOf("UNKNOWN", "p", "", null)) assertEquals(VehicleGear.UNKNOWN, VehicleGear.fromAssist(gear))
        assertEquals(VehiclePlaybackMode.AUDIO_ONLY, drive.vehiclePlaybackMode)
        val audioOff = drive.copy(settings = drive.settings.copy(automaticDriveAudio = false))
        assertEquals(VehiclePlaybackMode.PAUSED, audioOff.vehiclePlaybackMode)
        assertEquals(VehiclePlaybackMode.PAUSED, audioOff.copy(vehicleGear = VehicleGear.fromDiLink5(-1)).vehiclePlaybackMode)
        assertEquals(VehiclePlaybackMode.VIDEO, audioOff.copy(vehicleGear = VehicleGear.PARK).vehiclePlaybackMode)
        assertEquals(VehiclePlaybackMode.VIDEO, OzOTVUiState().vehiclePlaybackMode)
    }
}
