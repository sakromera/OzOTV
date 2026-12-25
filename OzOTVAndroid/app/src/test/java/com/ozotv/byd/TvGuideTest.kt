package com.ozotv.byd

import com.ozotv.byd.guide.CatchUp
import com.ozotv.byd.guide.XmltvParser
import com.ozotv.byd.model.EpgProgram
import com.ozotv.byd.model.ProviderProfile
import com.ozotv.byd.model.ProviderSourceType
import com.ozotv.byd.model.StreamItem
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.util.zip.GZIPOutputStream

class TvGuideTest {
    /** 2025-12-25 18:00 UTC */
    private val now = 1_766_685_600L
    private val news = StreamItem(id = "1", name = "UK| Sky News FHD", streamId = "1", epgChannelId = "SkyNews.uk", tvArchive = true, tvArchiveDays = 2)
    private val sport = StreamItem(id = "2", name = "beIN Sports 1 4K", streamId = "2")
    private val xml = """<?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE tv SYSTEM "http://127.0.0.1:1/xmltv.dtd">
        <tv>
          <channel id="skynews.uk"><display-name>Sky News</display-name></channel>
          <channel id="bein1"><display-name>beIN Sports 1</display-name></channel>
          <channel id="other"><display-name>Unknown</display-name></channel>
          <programme start="20251225200000 +0200" stop="20251225210000 +0200" channel="skynews.uk"><title>News &amp; Weather</title><desc>Live</desc></programme>
          <programme start="20251225170000 +0000" stop="20251225180000 +0000" channel="skynews.uk"><title>Earlier</title></programme>
          <programme start="20251220170000 +0000" stop="20251220180000 +0000" channel="skynews.uk"><title>Too Old</title></programme>
          <programme start="20251225193000" stop="20251225213000" channel="bein1"><title>Match</title></programme>
          <programme start="20251225193000" stop="20251225213000" channel="other"><title>Ignored</title></programme>"""

    @Test
    fun readsOnlyTheProvidersChannelsFromAnUnfinishedGzippedGuide() {
        val zipped = ByteArrayOutputStream().also { out -> GZIPOutputStream(out).use { it.write(xml.toByteArray()) } }.toByteArray()
        for (bytes in listOf(zipped, xml.toByteArray())) {
            val guide = XmltvParser.parse(bytes.inputStream(), listOf(news, sport), now)
            assertEquals(setOf("skynews.uk", "bein1"), guide.programs.keys)
            assertEquals(listOf("Earlier", "News & Weather"), guide.forChannel(news).map { it.title })
            assertEquals(now, guide.forChannel(news)[1].startEpochSec)
            assertTrue(guide.forChannel(news)[1].isNow(now + 60))
            assertEquals(listOf("Match"), guide.forChannel(sport).map { it.title })
            assertTrue(guide.forChannel(StreamItem(id = "3", name = "Elsewhere")).isEmpty())
        }
    }

    @Test
    fun buildsCatchUpLinks() {
        val provider = ProviderProfile("p", "Home", ProviderSourceType.XTREAM, server = "http://tv.example.com:8080/", username = "a b", password = "p/w")
        val program = EpgProgram("x", "Earlier", null, now - 3_600, now - 1_790)
        assertEquals("http://tv.example.com:8080/timeshift/a%20b/p%2Fw/31/2025-12-25:17-00/1.ts", CatchUp.url(news, program, provider))
        val playlist = ProviderProfile("m", "List", ProviderSourceType.M3U, m3uUrl = "http://x/list.m3u")
        assertNull(CatchUp.url(news, program, playlist))
        val templated = news.copy(catchupSource = "?utc={utc}&lutc=\${end}", directSource = "http://x/1.m3u8?token=1")
        assertEquals("http://x/1.m3u8?token=1&utc=${now - 3_600}&lutc=${now - 1_790}", CatchUp.url(templated, program, playlist))

        assertTrue(CatchUp.isAvailable(program, news, now))
        assertFalse(CatchUp.isAvailable(program, sport, now))
        assertFalse(CatchUp.isAvailable(program, news, now + 3 * 86_400))
        assertFalse(CatchUp.isAvailable(EpgProgram("y", "Later", null, now + 60, now + 120), news, now))
    }
}
