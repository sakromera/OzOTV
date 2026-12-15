package com.ozotv.byd

import com.ozotv.byd.data.M3UParser
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class M3UParserTest {

    @Test
    fun parsesLiveMoviesAndSeriesWithAttributesAndEpg() {
        val sample = """
            #EXTM3U url-tvg="https://epg.example.com/guide.xml"
            #EXTINF:-1 tvg-id="bbc.one" tvg-logo="https://img.example.com/bbc.png" group-title="UK News",BBC News HD
            https://streams.example.com/live/bbc.m3u8
            #EXTINF:-1 group-title="Action Movies",Big Buck Bunny (2008)
            https://streams.example.com/movie/bbb.mp4
            #EXTINF:-1 group-title="TV Shows",Space Odyssey S01E02
            https://streams.example.com/series/space_s01e02.mkv
        """.trimIndent()

        val result = M3UParser.parse(sample)

        assertEquals("https://epg.example.com/guide.xml", result.embeddedEpgUrl)
        assertEquals(1, result.live.size)
        assertEquals(1, result.movies.size)
        assertEquals(1, result.series.size)

        assertEquals("BBC News HD", result.live.first().name)
        assertEquals("bbc.one", result.live.first().epgChannelId)
        assertEquals("https://img.example.com/bbc.png", result.live.first().artwork)
        assertEquals("Big Buck Bunny (2008)", result.movies.first().name)
        assertEquals("mp4", result.movies.first().containerExtension)
        assertEquals("Space Odyssey S01E02", result.series.first().name)
        assertTrue(result.liveCategories.any { it.name == "UK News" })
    }

    @Test
    fun handlesCommasInsideQuotedAttributesAndExtGrpOverride() {
        val sample = """
            #EXTM3U
            #EXTGRP:Sports, Live
            #EXTINF:-1 tvg-name="BeIN, 1",BeIN Sports 1
            http://iptv.local/live/101.ts
        """.trimIndent()

        val result = M3UParser.parse(sample)
        assertEquals(1, result.live.size)
        assertEquals("BeIN Sports 1", result.live.first().name)
        assertEquals("Sports, Live", result.liveCategories.first().name)
    }
}
