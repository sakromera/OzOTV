package com.ozotv.byd

import com.ozotv.byd.data.LowDataVariantMatcher
import com.ozotv.byd.data.XtreamUrlResolver
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.ProviderProfile
import com.ozotv.byd.model.ProviderSourceType
import com.ozotv.byd.model.StreamItem
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class XtreamAndLowDataTest {

    @Test
    fun resolvesXtreamUrlsAndDirectSources() {
        val provider = ProviderProfile(
            id = "p1",
            name = "Test",
            sourceType = ProviderSourceType.XTREAM,
            server = "provider.example:8080/",
            username = "alice",
            password = "secret"
        )

        val liveItem = StreamItem(id = "42", name = "News", streamId = "42")
        val movieItem = StreamItem(id = "99", name = "Film", streamId = "99", containerExtension = "mkv")
        val directItem = StreamItem(id = "1", name = "Direct", directSource = "https://cdn.example/demo.m3u8")

        assertEquals(
            "http://provider.example:8080/live/alice/secret/42.ts",
            XtreamUrlResolver.resolvePlaybackUrl(liveItem, LibrarySection.LIVE, provider)
        )
        assertEquals(
            "http://provider.example:8080/movie/alice/secret/99.mkv",
            XtreamUrlResolver.resolvePlaybackUrl(movieItem, LibrarySection.MOVIES, provider)
        )
        assertEquals(
            "https://cdn.example/demo.m3u8",
            XtreamUrlResolver.resolvePlaybackUrl(directItem, LibrarySection.MOVIES, provider)
        )
    }

    @Test
    fun encodesSpecialCharactersInXtreamCredentials() {
        val provider = ProviderProfile(
            id = "p2",
            name = "Special",
            sourceType = ProviderSourceType.XTREAM,
            server = "https://tv.example.com:8443",
            username = "user name",
            password = "p#ss?word%1"
        )
        val liveItem = StreamItem(id = "7", name = "Live", streamId = "7")
        assertEquals(
            "https://tv.example.com:8443/live/user%20name/p%23ss%3Fword%251/7.ts",
            XtreamUrlResolver.resolvePlaybackUrl(liveItem, LibrarySection.LIVE, provider)
        )
    }

    @Test
    fun expandsTmdbArtworkHashAndParsesYear() {
        assertEquals(
            "https://image.tmdb.org/t/p/w500/xOMo8BRK7PfcJv9JCnx7s5hj0PX.jpg",
            XtreamUrlResolver.parseArtworkUrl("/xOMo8BRK7PfcJv9JCnx7s5hj0PX.jpg", isBackdrop = false)
        )
        assertEquals(2024, XtreamUrlResolver.parseYear("2024-03-01"))
        assertEquals(2019, XtreamUrlResolver.parseYear("Movie Title (2019)"))
    }

    @Test
    fun picksLowestBandwidthSiblingForLowDataMode() {
        val uhd = StreamItem(id = "1", name = "Sky Sports Main Event 4K")
        val fhd = StreamItem(id = "2", name = "Sky Sports Main Event FHD")
        val sd = StreamItem(id = "3", name = "Sky Sports Main Event SD")

        val match = LowDataVariantMatcher.preferredLowDataVariant(uhd, listOf(uhd, fhd, sd))
        assertNotNull(match)
        assertEquals("3", match?.variant?.id)
        assertEquals("SD", match?.qualityLabel)

        // Already SD returns null (no lower sibling)
        assertNull(LowDataVariantMatcher.preferredLowDataVariant(sd, listOf(uhd, fhd, sd)))
    }
}
