package com.ozotv.byd

import com.ozotv.byd.data.LowDataVariantMatcher
import com.ozotv.byd.data.PlaybackSourcePolicy
import com.ozotv.byd.data.XtreamUrlResolver
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.ProfileDataBundle
import com.ozotv.byd.model.ProviderCatalogReconciler
import com.ozotv.byd.model.ProviderDataSurface
import com.ozotv.byd.model.ProviderProfile
import com.ozotv.byd.model.ProviderSourceType
import com.ozotv.byd.model.ProviderSwitchAction
import com.ozotv.byd.model.ProviderSwitchPolicy
import com.ozotv.byd.model.ProviderSwitchSummary
import com.ozotv.byd.model.SavedItemEntry
import com.ozotv.byd.model.StreamItem
import com.ozotv.byd.model.WatchHistoryEntry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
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
    fun recoversUnrecognizedLiveStreamsWithoutRewritingDirectSources() {
        val provider = ProviderProfile("fixture", "Fixture", ProviderSourceType.XTREAM, "https://provider.example/portal/", "viewer", "fixture")
        val channel = StreamItem(id = "42", name = "News", streamId = "42")
        val ts = XtreamUrlResolver.resolvePlaybackUrl(channel, LibrarySection.LIVE, provider)!!
        val hls = XtreamUrlResolver.resolveXtreamLiveHlsFallback(channel, provider)
        assertEquals("https://provider.example/portal/live/viewer/fixture/42.m3u8", hls)
        assertEquals(ts, PlaybackSourcePolicy.liveHlsRetry(ts, hls, ts, "Application/Vnd.Apple.MpegURL; charset=utf-8"))
        assertEquals(ts, PlaybackSourcePolicy.liveHlsRetry(ts, hls, "https://cdn.example/live.M3U8?token=fixture", null))
        assertEquals(hls, PlaybackSourcePolicy.liveHlsRetry(ts, hls, ts, "application/octet-stream"))

        val direct = "https://cdn.example/watch?id=12"
        assertNull(XtreamUrlResolver.resolveXtreamLiveHlsFallback(channel.copy(directSource = direct), provider))
        assertEquals(direct, PlaybackSourcePolicy.liveHlsRetry(direct, null, direct, "text/plain"))
        assertNull(PlaybackSourcePolicy.liveHlsRetry(direct, null, direct, "text/html"))
        assertNull(PlaybackSourcePolicy.liveHlsRetry(hls!!, null, hls, null))
    }

    @Test
    fun distinguishesForbiddenStreamsFromTransientFailures() {
        val denied = PlaybackSourcePolicy.failure(403, invalidFormat = false)
        assertFalse(denied.retryable)
        assertTrue(denied.message.contains("HTTP 403"))
        assertFalse(PlaybackSourcePolicy.failure(null, invalidFormat = true).retryable)
        assertTrue(PlaybackSourcePolicy.failure(503, invalidFormat = false).retryable)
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

    @Test
    fun providerSwitchPolicyCoversEverySurface() {
        assertEquals(ProviderDataSurface.entries.size, ProviderSwitchPolicy.rules.size)
        assertEquals(ProviderSwitchAction.KEEP, ProviderSwitchPolicy.rule(ProviderDataSurface.PREFERENCES_AND_PROFILES).action)
        assertEquals(ProviderSwitchAction.ATTACH_TO_PROVIDER, ProviderSwitchPolicy.rule(ProviderDataSurface.FAVOURITES).action)
        assertEquals(ProviderSwitchAction.ATTACH_TO_PROVIDER, ProviderSwitchPolicy.rule(ProviderDataSurface.WATCH_HISTORY_AND_CONTINUE_WATCHING).action)
        assertEquals(ProviderSwitchAction.CLEAR, ProviderSwitchPolicy.rule(ProviderDataSurface.CATALOG_AND_EPG_CACHE).action)
    }

    @Test
    fun reconcilesAttachedBundleAndPrunesUnavailableItems() {
        val oldFavValid = StreamItem(id = "10", name = "Old Name", streamId = "10", directSource = "https://old/10.mp4")
        val oldFavDead = StreamItem(id = "11", name = "Removed Film", streamId = "11", directSource = "https://old/11.mp4")
        val fresh10 = StreamItem(id = "10", name = "Fresh Name", streamId = "10", directSource = "https://fresh/10.mp4")

        val bundle = ProfileDataBundle(
            favourites = listOf(
                SavedItemEntry(entryId = "MOVIES-10", section = LibrarySection.MOVIES, item = oldFavValid),
                SavedItemEntry(entryId = "MOVIES-11", section = LibrarySection.MOVIES, item = oldFavDead)
            ),
            watchLater = listOf(
                SavedItemEntry(entryId = "MOVIES-11", section = LibrarySection.MOVIES, item = oldFavDead)
            ),
            watchHistory = listOf(
                WatchHistoryEntry(entryId = "MOVIES-10", section = LibrarySection.MOVIES, item = oldFavValid, positionMs = 30_000L, durationMs = 120_000L),
                WatchHistoryEntry(entryId = "MOVIES-11", section = LibrarySection.MOVIES, item = oldFavDead, positionMs = 15_000L, durationMs = 120_000L)
            )
        )

        val reconciled = ProviderCatalogReconciler.reconcileBundle(
            bundle = bundle,
            catalog = mapOf(LibrarySection.MOVIES to listOf(fresh10))
        )

        assertEquals(3, reconciled.prunedCount)
        assertEquals(1, reconciled.bundle.favourites.size)
        assertEquals("https://fresh/10.mp4", reconciled.bundle.favourites.first().item.directSource)
        assertTrue(reconciled.bundle.watchLater.isEmpty())
        assertEquals(1, reconciled.bundle.watchHistory.size)
        assertEquals("Fresh Name", reconciled.bundle.watchHistory.first().item.name)

        val summary = ProviderSwitchSummary(
            targetProviderName = "Provider B",
            restoredFavouritesCount = 1,
            restoredHistoryCount = 1,
            prunedUnavailableCount = 3,
            clearedEpgCount = 5
        )
        assertEquals("Switched to Provider B", summary.headline)
        assertTrue(summary.details.any { it.contains("Removed 3 unavailable items") })
        assertTrue(summary.details.any { it.contains("Cleared cached EPG") })

        // Case-sensitive M3U URLs must have distinct accountKeys, and M3U row reordering preserves bookmarks via exact URL match
        val m3uA = ProviderProfile(id = "a", name = "A", sourceType = ProviderSourceType.M3U, m3uUrl = "https://Host.Example/Playlist.m3u")
        val m3uB = ProviderProfile(id = "b", name = "B", sourceType = ProviderSourceType.M3U, m3uUrl = "https://host.example/playlist.m3u")
        assertTrue(m3uA.accountKey != m3uB.accountKey)
        val movedOld = StreamItem(id = "m3u-1-xyz", name = "News", streamId = "m3u-1-xyz", directSource = "https://cdn.example/news.m3u8")
        val movedNew = StreamItem(id = "m3u-8-xyz", name = "News", streamId = "m3u-8-xyz", directSource = "https://cdn.example/news.m3u8")
        val movedRec = ProviderCatalogReconciler.reconcileBundle(
            bundle = ProfileDataBundle(favourites = listOf(SavedItemEntry(entryId = "LIVE-m3u-1-xyz", section = LibrarySection.LIVE, item = movedOld))),
            catalog = mapOf(LibrarySection.LIVE to listOf(movedNew))
        )
        assertEquals(0, movedRec.prunedCount)
        assertEquals("m3u-8-xyz", movedRec.bundle.favourites.first().item.id)
    }
}
