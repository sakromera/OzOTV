package com.ozotv.byd

import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.NewEpisodeAlert
import com.ozotv.byd.model.NewEpisodes
import com.ozotv.byd.model.NewEpisodes.Review
import com.ozotv.byd.model.SeriesEpisodeCheck
import com.ozotv.byd.model.StreamItem
import com.ozotv.byd.model.WatchHistory
import com.ozotv.byd.model.WatchHistoryEntry
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WatchHistoryTest {
    private val t0 = 1_790_000_000_000L
    private val t1 = t0 + 3_600_000L
    private val t2 = t0 + 7_200_000L
    private val show = StreamItem(id = "fin", name = "Finished Show")
    private val showId = "SERIES-fin"
    private fun ep(id: String, number: Int) = StreamItem(id = id, name = id, episodeNumber = number)
    private val e1 = ep("e1", 1)
    private val e2 = ep("e2", 2)
    private val e3 = ep("e3", 3)
    private val s2e1 = ep("s2e1", 1)
    private val s2e2 = ep("s2e2", 2)
    private val all = listOf(e1, e2, e3, s2e1)
    private val seasonOf: (String) -> Int? = { if (it.startsWith("s2")) 2 else 1 }

    private fun movie(id: String, at: Long) = WatchHistoryEntry(
        "MOVIES-$id", LibrarySection.MOVIES, StreamItem(id = id, name = id), 900_000L, 6_000_000L, at
    )

    private val watching = movie("mov", t2)
    private val finished = WatchHistoryEntry(
        showId, LibrarySection.SERIES, show, 2_600_000L, 2_700_000L, t0,
        seasonNumber = 1, completedEpisodeIds = setOf("e3"), episode = e3
    )

    private fun start(from: List<WatchHistoryEntry>, episode: StreamItem, at: Long) =
        WatchHistory.recordStart(from, LibrarySection.SERIES, show, episode, seasonOf(episode.id), at)

    private fun progress(from: List<WatchHistoryEntry>, id: String, pos: Long, at: Long, next: StreamItem? = null) =
        WatchHistory.updateProgress(from, showId, id, pos, 2_700_000L, next, next?.let { seasonOf(it.id) }, at)

    private fun queue(from: List<WatchHistoryEntry>, at: Long, new: List<StreamItem> = listOf(s2e1)) =
        WatchHistory.queueNewEpisodes(from, show, new, all, seasonOf = seasonOf, nowMs = at)

    private fun merged(a: WatchHistoryEntry, b: WatchHistoryEntry) =
        WatchHistory.merge(listOf(a), null, emptyMap(), listOf(b), null, emptyMap()).entries.single()

    /** The result must hold whichever order the copies arrive in, and merging again must change nothing. */
    private fun settled(vararg copies: WatchHistoryEntry, check: (WatchHistoryEntry) -> Boolean) {
        fun <T> orders(items: List<T>): List<List<T>> =
            if (items.size < 2) listOf(items) else items.flatMap { head -> orders(items - head).map { listOf(head) + it } }
        for (order in orders(copies.toList())) {
            val result = order.reduce(::merged)
            assertTrue("$result", check(result))
            assertEquals(result, merged(result, result))
        }
    }

    @Test
    fun foldsPerEpisodeRowsIntoOneRowPerSeries() {
        fun legacy(episode: StreamItem, pos: Long, at: Long, done: Set<String> = emptySet()) = WatchHistoryEntry(
            "SERIES-${episode.id}", LibrarySection.SERIES, episode, pos, 2_700_000L, at,
            seriesId = "fin", seriesName = "Finished Show", seasonNumber = 1, completedEpisodeIds = done
        )
        val migrated = WatchHistory.migrateLegacy(
            listOf(legacy(e3, 600_000L, t2, setOf("e1")), watching.copy(updatedAtMs = t1), legacy(e2, 300_000L, t0), legacy(e1, 2_650_000L, t0))
        )
        assertEquals(listOf(showId, "MOVIES-mov"), migrated.map { it.entryId })
        val row = migrated.first()
        assertEquals("e3", row.episode?.id)
        assertEquals(600_000L, row.resumeMs("e3"))
        assertEquals(300_000L, row.resumeMs("e2"))
        assertTrue(row.isEpisodeWatched("e1") && !row.isEpisodeWatched("e2"))
        assertEquals(migrated, WatchHistory.migrateLegacy(migrated))
    }

    @Test
    fun finishingAnEpisodeQueuesTheNextOneAcrossSeasons() {
        val playing = start(emptyList(), e3, t0)
        val next = WatchHistory.nextUnwatched("e3", all, playing.single(), allowWrap = false)
        val done = progress(playing, "e3", 2_600_000L, t1, next).single()
        assertEquals("s2e1", done.episode?.id)
        assertEquals(2, done.seasonNumber)
        assertTrue(done.isContinueWatchingCandidate && done.isEpisodeWatched("e3"))
        // The finished episode keeps playing its credits; that must not move the pointer back.
        assertEquals(listOf(done), progress(listOf(done), "e3", 2_690_000L, t1 + 1))
    }

    @Test
    fun markingWatchedKeepsYourPlaceAndSkipsWatchedEpisodes() {
        val partway = progress(start(emptyList(), e2, t0), "e2", 600_000L, t0)
        val kept = WatchHistory.setEpisodesWatched(partway, show, listOf(e1), true, all, seasonOf, t1).single()
        assertEquals(600_000L, kept.resumeMs("e2"))
        val finale = WatchHistory.setEpisodesWatched(emptyList(), show, listOf(s2e1), true, all, seasonOf, t1).single()
        assertEquals("e1", finale.episode?.id)
        val everything = WatchHistory.setEpisodesWatched(emptyList(), show, all, true, all, seasonOf, t1)
        assertFalse(everything.single().isContinueWatchingCandidate)
        val undone = WatchHistory.setEpisodesWatched(everything, show, listOf(e2), false, all, seasonOf, t2).single()
        assertEquals("e2", undone.episode?.id)
        assertTrue(undone.isEpisodeWatched("e1") && undone.isEpisodeWatched("s2e1") && !undone.isEpisodeWatched("e2"))
    }

    @Test
    fun finishedSeriesReturnsBehindTheCurrentTitleWhenItGainsAnEpisode() {
        assertEquals(Review.FinishedSeriesHasNew(listOf(s2e1)), NewEpisodes.review(finished, true, all, 3))
        assertEquals(Review.UpToDate, NewEpisodes.review(finished, true, listOf(e1, e2, e3), 3))
        val upNext = WatchHistory.continueWatching(queue(listOf(watching, finished), t2 + 60_000L))
        assertEquals(listOf("MOVIES-mov", showId), upNext.map { it.entryId })
        assertEquals("s2e1", upNext[1].episode?.id)
        assertTrue(listOf("e1", "e2", "e3").all(upNext[1]::isEpisodeWatched))

        val second = WatchHistory.queueNewEpisodes(
            queue(listOf(watching, finished), t2), StreamItem(id = "aaa", name = "B"), listOf(s2e1), all, nowMs = t2
        )
        val synced = WatchHistory.merge(second, null, emptyMap(), second.reversed(), null, emptyMap()).entries
        assertEquals(second, synced)
    }

    @Test
    fun alreadyWatchedCoversOnlyEpisodesThatExistedThen() {
        val marked = WatchHistory.markAlreadyWatched(emptyList(), LibrarySection.SERIES, show, nowMs = t1).single()
        assertEquals(Review.NeedsWatchedSnapshot, NewEpisodes.review(marked, true, all, 1))
        val recorded = marked.copy(markedWatchedEpisodeIds = setOf("e1", "e3", "s2e1"))
        assertEquals(Review.FinishedSeriesHasNew(listOf(e2)), NewEpisodes.review(recorded, true, all, null))
        assertEquals(recorded.markedWatchedEpisodeIds, merged(marked, recorded).markedWatchedEpisodeIds)
        val replayed = start(listOf(recorded), e1, t2).single()
        assertTrue(replayed.isEpisodeWatched("e3"))

        val check = SeriesEpisodeCheck(t2, wasMarkedWatched = true)
        assertEquals(Review.FinishedSeriesHasNew(listOf(s2e1)), NewEpisodes.review(null, true, all, 3, check))
        assertEquals(Review.UpToDate, NewEpisodes.review(null, true, all, 3, check.copy(wasMarkedWatched = false)))
    }

    @Test
    fun whatTheUserDoesBeatsAnotherDevicesLaterScan() {
        val queued = queue(listOf(watching, finished), t2)[1]
        val lateScan = queue(listOf(watching, finished), t2 + 86_400_000L)[1]
        val started = start(listOf(queued), s2e1, t1)
        val tenMinutes = progress(started, "s2e1", 600_000L, t1 + 600_000L).single()
        val removed = WatchHistory.removeFromUpNext(listOf(queued), showId, 5).single()
        val removedPartway = WatchHistory.removeFromUpNext(listOf(tenMinutes), showId).single()
        val skipped = start(listOf(tenMinutes), s2e2, t1 + 700_000L).single()
        val removedNext = WatchHistory.removeFromUpNext(progress(started, "s2e1", 2_600_000L, t1 + 2_600_000L, s2e2), showId).single()
        val playedAgain = start(listOf(removed), s2e1, t1).single()
        val unmarked = WatchHistory.setEpisodesWatched(listOf(queued), show, listOf(s2e1), false, all, seasonOf, t1).single()

        settled(lateScan, removed) { it.hiddenFromContinueWatching && it.removedAtEpisodeCount == 5 }
        settled(lateScan, tenMinutes, removedPartway) { it.hiddenFromContinueWatching && it.positionMs == 600_000L }
        settled(lateScan, removedNext) { it.hiddenFromContinueWatching && it.episode?.id == "s2e2" }
        settled(lateScan, tenMinutes) { it.resumeMs("s2e1") == 600_000L && it.isContinueWatchingCandidate }
        settled(lateScan, skipped) { it.resumeMs("s2e1") == 600_000L }
        settled(lateScan, removed, playedAgain) { !it.hiddenFromContinueWatching }
        settled(lateScan, removed, unmarked) { !it.hiddenFromContinueWatching }

        // Replaying an old episode while a later one is queued keeps the place through a sync.
        val replay = start(listOf(queued), e2, t2 + 300_000L).single()
        val synced = merged(replay, queued)
        assertEquals("e2", synced.episode?.id)
        assertEquals(700_000L, progress(listOf(synced), "e2", 700_000L, t2 + 900_000L).single().resumeMs("e2"))
    }

    @Test
    fun unwatchedMarksAndDeletionsSurviveOlderCopies() {
        val old = finished.copy(completedEpisodeIds = setOf("e1", "e3"), episodePositionsMs = mapOf("e1" to 500_000L))
        val unmarked = WatchHistory.setEpisodesWatched(listOf(old), show, listOf(e1), false, all, seasonOf, t1).single()
        val otherActivity = start(listOf(old), s2e1, t2).single()
        settled(unmarked, old) { !it.isEpisodeWatched("e1") && it.resumeMs("e1") == 0L }
        settled(unmarked, old, otherActivity) { !it.isEpisodeWatched("e1") && it.isEpisodeWatched("e3") }
        val result = WatchHistory.merge(emptyList(), null, mapOf(showId to t1), listOf(old, watching), t0 - 1, emptyMap())
        assertEquals(listOf("MOVIES-mov"), result.entries.map { it.entryId })
    }

    @Test
    fun announcementsFollowTheQueuedEpisode() {
        fun alert(series: String, episode: String?) = NewEpisodeAlert(series, series, 3, 4, t2, episode)
        val queued = queue(listOf(watching, finished), t2)[1]
        assertEquals(Review.Grew(1, "s2e1"), NewEpisodes.review(queued, false, all, 3))
        val removed = WatchHistory.removeFromUpNext(listOf(queued), showId, 5).single()
        val playing = progress(start(listOf(queued), s2e1, t2), "s2e1", 600_000L, t2).single()
        for (entry in listOf(removed, playing)) {
            assertEquals(Review.UpToDate, NewEpisodes.review(entry, false, all, 3))
            assertTrue(alert("fin", "s2e1").isResolved(entry))
        }
        assertEquals(Review.UpToDate, NewEpisodes.review(removed, false, all + s2e2, 3))
        assertEquals(Review.Grew(1, null), NewEpisodes.review(removed, false, all + s2e2 + ep("s2e3", 3), 3))

        val older = progress(start(listOf(queued), e1, t2), "e1", 600_000L, t2).single()
        assertFalse(alert("fin", "s2e1").isVisible(older) || alert("fin", "s2e1").isResolved(older))

        fun ids(history: List<WatchHistoryEntry>, remote: NewEpisodeAlert) =
            NewEpisodes.mergeAlerts(listOf(alert("fin", "s2e1")), t1, listOf(remote), t2, history).map { it.seriesId to it.episodeId }
        assertEquals(listOf("other" to null, "fin" to "s2e1"), ids(listOf(queued), alert("other", null)))
        assertEquals(listOf("other" to null), ids(listOf(playing), alert("other", null)))
        assertEquals(listOf("fin" to "s2e1"), ids(listOf(queued), alert("fin", null)))
    }

    @Test
    fun scansReachEverySeriesEvenWhenTheProviderAllowsOneRequest() {
        val ids = (1..20).map { "s$it" }
        val checks = HashMap<String, SeriesEpisodeCheck>()
        repeat(60) { round -> checks[NewEpisodes.scanBatch(ids, checks).first()] = SeriesEpisodeCheck(t0 + round) }
        assertEquals(ids.toSet(), checks.keys)
        assertTrue(NewEpisodes.scanBatch(ids, checks).containsAll(listOf("s1", "s2")))
        assertNull(WatchHistory.nextUnwatched("missing", all, null))
    }

    @Test
    fun downloadsOnlyLeadToTheDirectlyFollowingEpisode() {
        fun episode(id: String, number: Int?) = StreamItem(id = id, name = id, episodeNumber = number)
        val current = episode("s1e2", 2)
        val request = com.ozotv.byd.model.PlaybackRequest(
            LibrarySection.SERIES, current, "file:///x", seasonNumber = 1, isOffline = true,
            seasonByEpisodeId = mapOf("s1e2" to 1, "s1e3" to 1, "s1e5" to 1, "s2e1" to 2)
        )
        assertTrue(request.mayFollow(episode("s1e3", 3)) && request.mayFollow(episode("s1e5", null)))
        assertFalse(request.mayFollow(episode("s1e5", 5)) || request.mayFollow(episode("s2e1", 1)))
        assertTrue(request.copy(hasFullSeriesQueue = true).mayFollow(episode("s1e5", 5)))
    }
}
