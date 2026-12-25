package com.ozotv.byd

import com.ozotv.byd.data.SubtitleSearch
import com.ozotv.byd.data.Trakt
import com.ozotv.byd.data.TraktConfig
import com.ozotv.byd.discover.Titles
import kotlinx.serialization.json.Json
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SubtitlesAndTraktTest {
    @Test
    fun readsSearchResultsAndSkipsUnplayableFormats() {
        val rows = """[
            {"IDSubtitleFile":"1","SubFileName":"Dune.srt","LanguageName":"Arabic","SubFormat":"srt","SubDownloadLink":"https://dl.opensubtitles.org/1.gz"},
            {"IDSubtitleFile":"2","SubFileName":"Dune.sub","LanguageName":"Arabic","SubFormat":"sub","SubDownloadLink":"https://dl.opensubtitles.org/2.gz"},
            {"IDSubtitleFile":"3","SubFormat":"srt"}]"""
        assertEquals(listOf("1"), SubtitleSearch.parse(Json, rows).map { it.id })
        assertEquals(emptyList<Any>(), SubtitleSearch.parse(Json, "<html>"))
    }

    @Test
    fun readsOldEncodingsAndShiftsTimes() {
        val arabic = "مرحبا"
        assertEquals(arabic, SubtitleSearch.decode(arabic.toByteArray(charset("windows-1256")), "ar"))
        assertEquals(arabic, SubtitleSearch.decode("\uFEFF$arabic".toByteArray(), "ar"))
        val srt = "1\n00:00:01,500 --> 00:59:59,900\nHi at 10:30"
        assertEquals("1\n00:00:02,000 --> 01:00:00,400\nHi at 10:30", SubtitleSearch.shifted(srt, 500))
        assertEquals("1\n00:00:00,000 --> 00:59:57,900\nHi at 10:30", SubtitleSearch.shifted(srt, -2_000))
        assertEquals("[Events]\nDialogue: 0,0:00:02.50,0:00:04.00,x", SubtitleSearch.shifted("[Events]\nDialogue: 0,0:00:01.50,0:00:03.00,x", 1_000))
    }

    @Test
    fun buildsTraktRequestsOnlyWhenSetUp() {
        val config = TraktConfig(true, " id ", "token")
        assertNull(Trakt.request(config.copy(enabled = false), Trakt.Action.START, "Dune", null, null, null, 1.0))
        assertNull(Trakt.request(config.copy(accessToken = ""), Trakt.Action.START, "Dune", null, null, null, 1.0))
        val request = Trakt.request(config, Trakt.Action.STOP, "Show", null, 2, 5, 120.0)!!
        assertEquals("https://api.trakt.tv/scrobble/stop", request.url.toString())
        assertEquals("id", request.header("trakt-api-key"))
        val body = Buffer().also { request.body!!.writeTo(it) }.readUtf8()
        assertEquals("""{"progress":100.0,"show":{"title":"Show"},"episode":{"season":2,"number":5}}""", body)
    }

    @Test
    fun cleansTitlesForLookup() {
        assertEquals("Dune Part Two", Titles.lookup("EN| Dune Part Two (2024) 4K HDR"))
        assertEquals("1917", Titles.lookup("1917"))
        assertEquals("Blade Runner 2049", Titles.lookup("Blade Runner 2049 [FHD]"))
    }
}
