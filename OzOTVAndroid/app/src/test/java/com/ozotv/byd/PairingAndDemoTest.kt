package com.ozotv.byd

import com.ozotv.byd.data.DemoCatalog
import com.ozotv.byd.data.PhonePairingServer
import com.ozotv.byd.model.AppSettings
import com.ozotv.byd.model.ProviderSourceType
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
}
