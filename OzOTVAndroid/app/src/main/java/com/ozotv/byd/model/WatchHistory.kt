package com.ozotv.byd.model

import kotlinx.serialization.Serializable

/**
 * One row per movie, channel or series. For a series, [item] is the series and [episode] is the episode the user is on,
 * matching the iPhone and Apple TV apps so the same rules and sync apply everywhere.
 */
@Serializable
data class WatchHistoryEntry(
    val entryId: String,
    val section: LibrarySection,
    val item: StreamItem,
    val positionMs: Long,
    val durationMs: Long,
    /** The user's last activity. Decides which device wins when histories are merged. */
    val updatedAtMs: Long = System.currentTimeMillis(),
    /** Only present on rows saved by older versions, which kept one row per episode. See [WatchHistory.migrateLegacy]. */
    val seriesId: String? = null,
    val seriesName: String? = null,
    val seasonNumber: Int? = null,
    val completedEpisodeIds: Set<String> = emptySet(),
    val episode: StreamItem? = null,
    val hiddenFromContinueWatching: Boolean = false,
    val episodePositionsMs: Map<String, Long> = emptyMap(),
    val episodeWatchedAtMs: Map<String, Long> = emptyMap(),
    val episodeUnwatchedAtMs: Map<String, Long> = emptyMap(),
    val manuallyMarkedWatched: Boolean = false,
    /** Episodes that existed when the whole series was marked watched; anything else is new. */
    val markedWatchedEpisodeIds: Set<String>? = null,
    /** Episode count when the series was removed from Up Next, so other devices don't announce those episodes again. */
    val removedAtEpisodeCount: Int? = null,
    /** When a scan put a new episode in Up Next. Only affects ordering, so real activity always wins when merging. */
    val queuedAtMs: Long? = null,
    val isQueuedNextEpisode: Boolean = false
) {
    val playableItem: StreamItem get() = episode ?: item

    val progressFraction: Float
        get() = if (durationMs > 0L) (positionMs.toFloat() / durationMs.toFloat()).coerceIn(0f, 1f) else 0f

    val isNearlyComplete: Boolean
        get() = durationMs >= 60_000L && progressFraction >= 0.90f

    val sortAtMs: Long get() = maxOf(updatedAtMs, queuedAtMs ?: Long.MIN_VALUE)

    val isContinueWatchingCandidate: Boolean
        get() = when {
            section == LibrarySection.LIVE || isNearlyComplete || hiddenFromContinueWatching -> false
            positionMs >= WatchHistory.RESUME_MIN_MS -> true
            else -> section == LibrarySection.SERIES && episode != null && isQueuedNextEpisode
        }

    fun isEpisodeWatched(episodeId: String): Boolean =
        completedEpisodeIds.contains(episodeId) ||
            (playableItem.id == episodeId && isNearlyComplete) ||
            (section == LibrarySection.SERIES && manuallyMarkedWatched)

    /** Unfinished position for the movie or a specific episode, or 0 when it should start from the beginning. */
    fun resumeMs(playableId: String): Long = when {
        playableItem.id == playableId -> if (!isNearlyComplete && positionMs >= WatchHistory.RESUME_MIN_MS) positionMs else 0L
        section == LibrarySection.SERIES -> episodePositionsMs[playableId]?.takeIf { it >= WatchHistory.RESUME_MIN_MS } ?: 0L
        else -> 0L
    }

    /** One scan can queue several series at the same moment; the ID keeps their order identical on every device. */
    fun sortsBefore(other: WatchHistoryEntry): Boolean =
        if (sortAtMs == other.sortAtMs) entryId < other.entryId else sortAtMs > other.sortAtMs

    internal fun datedCompletions(): Map<String, Long> =
        completedEpisodeIds.associateWith { episodeWatchedAtMs[it] ?: updatedAtMs }
}

object WatchHistory {
    const val MAX_ENTRIES = 50
    const val RESUME_MIN_MS = 10_000L
    private const val START_MIN_MS = 3_000L
    private const val MAX_SAVED_POSITIONS = 20

    data class Merged(
        val entries: List<WatchHistoryEntry>,
        val clearedAtMs: Long?,
        val deletedAtMs: Map<String, Long>
    )

    private fun trimPositions(map: Map<String, Long>, keep: String?): Map<String, Long> {
        if (map.size <= MAX_SAVED_POSITIONS) return map
        val copy = LinkedHashMap(map)
        for (key in map.keys) {
            if (copy.size <= MAX_SAVED_POSITIONS) break
            if (key != keep) copy.remove(key)
        }
        return copy
    }

    /** Older versions kept one row per episode. Folds those into one row per series without losing progress. */
    fun migrateLegacy(entries: List<WatchHistoryEntry>): List<WatchHistoryEntry> {
        fun isLegacy(e: WatchHistoryEntry) =
            e.section == LibrarySection.SERIES && e.episode == null && !e.seriesId.isNullOrBlank()
        if (entries.none(::isLegacy)) return entries
        val folded = entries.filter(::isLegacy).groupBy { it.seriesId!! }.map { (seriesId, rows) ->
            val newest = rows.maxBy { it.updatedAtMs }
            val watchedAt = HashMap<String, Long>()
            for (row in rows) {
                for (id in row.completedEpisodeIds) watchedAt.merge(id, row.updatedAtMs, ::minOf)
                if (row.isNearlyComplete) watchedAt.merge(row.item.id, row.updatedAtMs, ::minOf)
            }
            WatchHistoryEntry(
                entryId = "${LibrarySection.SERIES.name}-$seriesId",
                section = LibrarySection.SERIES,
                item = StreamItem(id = seriesId, name = newest.seriesName ?: newest.item.name, artwork = newest.item.artwork),
                positionMs = newest.positionMs,
                durationMs = newest.durationMs,
                updatedAtMs = newest.updatedAtMs,
                seasonNumber = newest.seasonNumber,
                completedEpisodeIds = watchedAt.keys.toSet(),
                episode = newest.item,
                episodePositionsMs = trimPositions(
                    rows.filter { !it.isNearlyComplete && it.positionMs >= RESUME_MIN_MS }.associate { it.item.id to it.positionMs },
                    newest.item.id
                ),
                episodeWatchedAtMs = watchedAt
            )
        }
        val current = entries.filterNot(::isLegacy)
        val taken = current.mapTo(HashSet()) { it.entryId }
        return (current + folded.filter { it.entryId !in taken }).sortedWith(ORDER)
    }

    fun recordStart(
        entries: List<WatchHistoryEntry>,
        section: LibrarySection,
        item: StreamItem,
        episode: StreamItem? = null,
        seasonNumber: Int? = null,
        nowMs: Long = System.currentTimeMillis()
    ): List<WatchHistoryEntry> {
        val entryId = item.entryId(section)
        val targetId = (episode ?: item).id
        val existing = entries.firstOrNull { it.entryId == entryId }
        val keepProgress = existing != null && existing.playableItem.id == targetId && !existing.isNearlyComplete

        val positions = LinkedHashMap(existing?.episodePositionsMs.orEmpty())
        val watchedAt = HashMap(existing?.datedCompletions().orEmpty())
        val unwatchedAt = HashMap(existing?.episodeUnwatchedAtMs.orEmpty())
        if (section == LibrarySection.SERIES && existing != null) {
            val previousId = existing.playableItem.id
            if (existing.manuallyMarkedWatched) {
                existing.markedWatchedEpisodeIds.orEmpty().forEach { watchedAt.putIfAbsent(it, existing.updatedAtMs) }
            } else if (existing.isNearlyComplete) {
                positions.remove(previousId)
                watchedAt.putIfAbsent(previousId, existing.updatedAtMs)
                unwatchedAt.remove(previousId)
            } else if (existing.positionMs >= START_MIN_MS) {
                positions[previousId] = existing.positionMs
            }
        }
        val saved = positions[targetId]?.takeIf { section == LibrarySection.SERIES && it >= START_MIN_MS }
        val keepQueued = section == LibrarySection.SERIES && episode != null && (
            watchedAt.isNotEmpty() || existing != null && (
                existing.isQueuedNextEpisode || existing.isContinueWatchingCandidate ||
                    existing.isNearlyComplete || existing.playableItem.id != targetId
                )
            )
        val started = WatchHistoryEntry(
            entryId = entryId,
            section = section,
            item = if (item.artwork == null) item.copy(artwork = existing?.item?.artwork) else item,
            positionMs = if (keepProgress) existing!!.positionMs else saved ?: 0L,
            durationMs = if (keepProgress) existing!!.durationMs else 0L,
            updatedAtMs = nowMs,
            seasonNumber = seasonNumber ?: existing?.seasonNumber?.takeIf { keepProgress },
            completedEpisodeIds = watchedAt.keys.toSet(),
            episode = episode,
            episodePositionsMs = trimPositions(positions, targetId),
            episodeWatchedAtMs = watchedAt,
            episodeUnwatchedAtMs = unwatchedAt,
            isQueuedNextEpisode = keepQueued
        )
        return (listOf(started) + entries.filter { it.entryId != entryId }).take(MAX_ENTRIES)
    }

    /**
     * Next unwatched episode after [currentId], falling back to an earlier one when [allowWrap] is set, so null then
     * means every other episode in [queue] is watched.
     */
    fun nextUnwatched(
        currentId: String,
        queue: List<StreamItem>,
        entry: WatchHistoryEntry?,
        allowWrap: Boolean = true
    ): StreamItem? {
        val index = queue.indexOfFirst { it.id == currentId }
        if (index < 0) return null
        fun unwatched(e: StreamItem) = entry?.isEpisodeWatched(e.id) != true
        return queue.drop(index + 1).firstOrNull(::unwatched)
            ?: if (allowWrap) queue.take(index).firstOrNull(::unwatched) else null
    }

    fun updateProgress(
        entries: List<WatchHistoryEntry>,
        entryId: String,
        playableId: String,
        positionMs: Long,
        durationMs: Long,
        nextEpisode: StreamItem? = null,
        nextSeasonNumber: Int? = null,
        nowMs: Long = System.currentTimeMillis()
    ): List<WatchHistoryEntry> {
        val index = entries.indexOfFirst { it.entryId == entryId }
        // After moving on to the next episode, late updates from the finished one are ignored.
        if (index < 0 || entries[index].playableItem.id != playableId) return entries
        val before = entries[index]
        var entry = before.copy(
            positionMs = positionMs.coerceAtLeast(0L),
            durationMs = if (durationMs > 0L) durationMs else before.durationMs,
            updatedAtMs = nowMs,
            episodeWatchedAtMs = before.datedCompletions(),
            isQueuedNextEpisode = before.isQueuedNextEpisode && positionMs < RESUME_MIN_MS
        )
        if (entry.section == LibrarySection.SERIES) {
            if (entry.isNearlyComplete) {
                entry = entry.copy(
                    completedEpisodeIds = entry.completedEpisodeIds + playableId,
                    episodePositionsMs = entry.episodePositionsMs - playableId,
                    episodeWatchedAtMs = entry.episodeWatchedAtMs + (playableId to nowMs),
                    episodeUnwatchedAtMs = entry.episodeUnwatchedAtMs - playableId
                )
                if (nextEpisode != null && nextEpisode.id !in entry.completedEpisodeIds) {
                    entry = entry.pointingAt(nextEpisode, nextSeasonNumber ?: entry.seasonNumber)
                }
            } else if (entry.positionMs >= RESUME_MIN_MS) {
                entry = entry.copy(
                    episodePositionsMs = trimPositions(entry.episodePositionsMs + (playableId to entry.positionMs), playableId)
                )
            }
        }
        return entries.toMutableList().also { it[index] = entry }
    }

    private fun WatchHistoryEntry.pointingAt(next: StreamItem, season: Int?): WatchHistoryEntry = copy(
        episode = next,
        seasonNumber = season,
        positionMs = episodePositionsMs[next.id]?.takeIf { it >= RESUME_MIN_MS } ?: 0L,
        durationMs = 0L,
        hiddenFromContinueWatching = false,
        isQueuedNextEpisode = true
    )

    fun setEpisodesWatched(
        entries: List<WatchHistoryEntry>,
        series: StreamItem,
        episodes: List<StreamItem>,
        watched: Boolean,
        allEpisodes: List<StreamItem>,
        seasonOf: (String) -> Int?,
        nowMs: Long = System.currentTimeMillis()
    ): List<WatchHistoryEntry> {
        if (episodes.isEmpty()) return entries
        val targets = episodes.mapTo(HashSet()) { it.id }
        val entryId = series.entryId(LibrarySection.SERIES)
        val index = entries.indexOfFirst { it.entryId == entryId }
        val existing = entries.getOrNull(index)

        if (!watched) {
            if (existing == null) return entries
            val dated = HashMap(existing.datedCompletions())
            if (existing.manuallyMarkedWatched) allEpisodes.forEach { dated.putIfAbsent(it.id, existing.updatedAtMs) }
            dated.keys.removeAll(targets)
            var current = existing.copy(
                completedEpisodeIds = dated.keys.toSet(),
                episodeWatchedAtMs = dated,
                episodeUnwatchedAtMs = existing.episodeUnwatchedAtMs + targets.associateWith { nowMs },
                episodePositionsMs = existing.episodePositionsMs - targets,
                manuallyMarkedWatched = false,
                markedWatchedEpisodeIds = null,
                updatedAtMs = nowMs
            )
            if (existing.playableItem.id in targets || existing.isNearlyComplete) {
                val first = allEpisodes.firstOrNull { it.id in targets } ?: episodes.first()
                current = current.pointingAt(first, seasonOf(first.id) ?: current.seasonNumber)
            }
            return entries.toMutableList().also { it[index] = current }
        }

        val dated = HashMap(existing?.datedCompletions().orEmpty())
        targets.forEach { dated[it] = nowMs }
        val base = (existing ?: WatchHistoryEntry(entryId, LibrarySection.SERIES, series, 0L, 0L)).copy(
            item = if (series.artwork == null) series.copy(artwork = existing?.item?.artwork) else series,
            updatedAtMs = nowMs,
            completedEpisodeIds = dated.keys.toSet(),
            episodeWatchedAtMs = dated,
            episodeUnwatchedAtMs = existing?.episodeUnwatchedAtMs.orEmpty() - targets,
            episodePositionsMs = existing?.episodePositionsMs.orEmpty() - targets,
            queuedAtMs = null
        )
        // Partway through another episode: keep the user's place there.
        if (existing != null && existing.playableItem.id !in targets && existing.positionMs >= RESUME_MIN_MS && !existing.isNearlyComplete) {
            return entries.toMutableList().also { it[index] = base }
        }
        val last = allEpisodes.indexOfLast { it.id in targets }
        val next = allEpisodes.drop(last + 1).firstOrNull { it.id !in dated } ?: allEpisodes.firstOrNull { it.id !in dated }
        val reset = base.copy(manuallyMarkedWatched = false, markedWatchedEpisodeIds = null, removedAtEpisodeCount = null)
        val updated = if (next != null) {
            reset.pointingAt(next, seasonOf(next.id) ?: existing?.seasonNumber)
        } else {
            val finished = allEpisodes.getOrNull(last) ?: episodes.last()
            reset.copy(
                episode = finished,
                seasonNumber = seasonOf(finished.id) ?: existing?.seasonNumber,
                positionMs = FINISHED_MS,
                durationMs = FINISHED_MS,
                hiddenFromContinueWatching = false,
                isQueuedNextEpisode = false
            )
        }
        return (listOf(updated) + entries.filter { it.entryId != entryId }).take(MAX_ENTRIES)
    }

    /** Marks a whole title watched. It goes to the end of history so it doesn't push out what the user is watching. */
    fun markAlreadyWatched(
        entries: List<WatchHistoryEntry>,
        section: LibrarySection,
        item: StreamItem,
        clearedAtMs: Long? = null,
        nowMs: Long = System.currentTimeMillis()
    ): List<WatchHistoryEntry> {
        val entryId = item.entryId(section)
        val marked = WatchHistoryEntry(
            entryId = entryId,
            section = section,
            item = item,
            positionMs = FINISHED_MS,
            durationMs = FINISHED_MS,
            updatedAtMs = maxOf(nowMs, (clearedAtMs ?: 0L) + 1_000L),
            hiddenFromContinueWatching = true,
            manuallyMarkedWatched = true
        )
        return entries.filter { it.entryId != entryId }.take(MAX_ENTRIES - 1) + marked
    }

    fun removeFromUpNext(entries: List<WatchHistoryEntry>, entryId: String, episodeCount: Int? = null): List<WatchHistoryEntry> =
        entries.map {
            if (it.entryId == entryId) it.copy(hiddenFromContinueWatching = true, removedAtEpisodeCount = episodeCount) else it
        }

    fun continueWatching(entries: List<WatchHistoryEntry>): List<WatchHistoryEntry> =
        entries.filter { it.isContinueWatchingCandidate }

    /** Puts the first of [newEpisodes] back in Up Next for a finished series, keeping older episodes watched. */
    fun queueNewEpisodes(
        entries: List<WatchHistoryEntry>,
        series: StreamItem,
        newEpisodes: List<StreamItem>,
        allEpisodes: List<StreamItem>,
        isMarkedWatched: Boolean = true,
        notBeforeMs: Long? = null,
        seasonOf: (String) -> Int? = { null },
        nowMs: Long = System.currentTimeMillis()
    ): List<WatchHistoryEntry> {
        val first = newEpisodes.firstOrNull() ?: return entries
        val entryId = series.entryId(LibrarySection.SERIES)
        val existing = entries.firstOrNull { it.entryId == entryId }
        val newIds = newEpisodes.mapTo(HashSet()) { it.id }

        val watchedAt = HashMap(existing?.datedCompletions().orEmpty())
        val fallbackDate = existing?.updatedAtMs ?: 0L
        if (existing != null && existing.isNearlyComplete && !existing.manuallyMarkedWatched) {
            watchedAt.putIfAbsent(existing.playableItem.id, fallbackDate)
        }
        if (isMarkedWatched || existing == null || existing.manuallyMarkedWatched) {
            // The whole series counted as watched, so older episodes stay watched even if history never recorded them.
            allEpisodes.forEach { if (existing?.episodeUnwatchedAtMs?.containsKey(it.id) != true) watchedAt.putIfAbsent(it.id, fallbackDate) }
        }
        watchedAt.keys.removeAll(newIds)

        val remaining = entries.filter { it.entryId != entryId }
        // Just newer than the finished row it came from, so it replaces that on every device but loses to anything the
        // user does. A series that aged out of history was last watched before everything still in it.
        val afterClear = notBeforeMs?.plus(1_000L)
        val updatedAt = when {
            existing != null -> maxOf(existing.updatedAtMs + 1_000L, afterClear ?: Long.MIN_VALUE)
            else -> afterClear ?: remaining.lastOrNull { !it.manuallyMarkedWatched }?.let { it.updatedAtMs - 1_000L } ?: nowMs
        }
        val behindLatest = remaining.firstOrNull { !it.manuallyMarkedWatched }?.let { it.sortAtMs - 1_000L } ?: nowMs
        val queued = WatchHistoryEntry(
            entryId = entryId,
            section = LibrarySection.SERIES,
            item = if (series.artwork == null) series.copy(artwork = existing?.item?.artwork) else series,
            positionMs = 0L,
            durationMs = 0L,
            updatedAtMs = updatedAt,
            completedEpisodeIds = watchedAt.keys.toSet(),
            episodePositionsMs = existing?.episodePositionsMs.orEmpty(),
            episodeWatchedAtMs = watchedAt,
            episodeUnwatchedAtMs = existing?.episodeUnwatchedAtMs.orEmpty(),
            queuedAtMs = minOf(nowMs, behindLatest)
        ).pointingAt(first, seasonOf(first.id) ?: existing?.seasonNumber)
        val slot = remaining.indexOfFirst { it.manuallyMarkedWatched || queued.sortsBefore(it) }.let { if (it < 0) remaining.size else it }
        return remaining.toMutableList().also { it.add(slot, queued) }.take(maxOf(MAX_ENTRIES, entries.size))
    }

    /** Merges two devices' histories: newest activity wins per title, and episode changes are kept from both. */
    fun merge(
        local: List<WatchHistoryEntry>,
        localClearedAtMs: Long?,
        localDeletedAtMs: Map<String, Long>,
        remote: List<WatchHistoryEntry>,
        remoteClearedAtMs: Long?,
        remoteDeletedAtMs: Map<String, Long>,
        limit: Int = MAX_ENTRIES
    ): Merged {
        val cleared = listOfNotNull(localClearedAtMs, remoteClearedAtMs).maxOrNull()
        val deleted = HashMap(localDeletedAtMs)
        remoteDeletedAtMs.forEach { (id, at) -> deleted.merge(id, at, ::maxOf) }
        val byId = LinkedHashMap<String, WatchHistoryEntry>()
        for (entry in local + remote) {
            if (cleared != null && entry.updatedAtMs <= cleared) continue
            if (deleted[entry.entryId]?.let { entry.updatedAtMs <= it } == true) continue
            byId[entry.entryId] = byId[entry.entryId]?.let { mergeEntry(it, entry) } ?: entry
        }
        return Merged(
            entries = byId.values.sortedWith(ORDER).take(limit),
            clearedAtMs = cleared,
            deletedAtMs = deleted.entries.sortedByDescending { it.value }.take(200).associate { it.key to it.value }
        )
    }

    private fun mergeEntry(a: WatchHistoryEntry, b: WatchHistoryEntry): WatchHistoryEntry {
        val bWins = b.updatedAtMs > a.updatedAtMs || (b.updatedAtMs == a.updatedAtMs && b.positionMs > a.positionMs)
        val winner = if (bWins) b else a
        val loser = if (bWins) a else b

        val unwatchedAt = HashMap(loser.episodeUnwatchedAtMs)
        winner.episodeUnwatchedAtMs.forEach { (id, at) -> unwatchedAt.merge(id, at, ::maxOf) }
        val watchedAt = HashMap(winner.datedCompletions())
        loser.datedCompletions().forEach { (id, at) -> watchedAt.merge(id, at, ::maxOf) }
        watchedAt.entries.removeAll { (id, at) -> unwatchedAt[id]?.let { it >= at } == true }
        unwatchedAt.keys.removeAll(watchedAt.keys)

        // Drop saved positions that a later "watched" or "unwatched" change replaced.
        val positions = LinkedHashMap<String, Long>()
        loser.episodePositionsMs.forEach { (id, pos) ->
            if (maxOf(unwatchedAt[id] ?: Long.MIN_VALUE, watchedAt[id] ?: Long.MIN_VALUE) < loser.updatedAtMs) positions[id] = pos
        }
        winner.episodePositionsMs.forEach { (id, pos) ->
            if (maxOf(unwatchedAt[id] ?: Long.MIN_VALUE, watchedAt[id] ?: Long.MIN_VALUE) <= winner.updatedAtMs) positions[id] = pos
        }

        // Pointing at an episode this copy already knew was watched means the user is replaying it.
        val isReplay = winner.playableItem.id in winner.completedEpisodeIds
        var merged = winner.copy(
            completedEpisodeIds = watchedAt.keys.toSet(),
            episodeWatchedAtMs = watchedAt,
            episodeUnwatchedAtMs = unwatchedAt,
            episodePositionsMs = positions,
            markedWatchedEpisodeIds = winner.markedWatchedEpisodeIds
                ?: loser.markedWatchedEpisodeIds?.takeIf { winner.manuallyMarkedWatched && loser.manuallyMarkedWatched }
        )
        if (merged.section == LibrarySection.SERIES && merged.isQueuedNextEpisode && !isReplay && merged.playableItem.id in watchedAt) {
            merged = if (!loser.isNearlyComplete && loser.playableItem.id !in watchedAt) {
                merged.copy(
                    episode = loser.episode,
                    seasonNumber = loser.seasonNumber,
                    positionMs = loser.positionMs,
                    durationMs = loser.durationMs,
                    isQueuedNextEpisode = loser.isQueuedNextEpisode
                )
            } else {
                merged.copy(isQueuedNextEpisode = false, positionMs = FINISHED_MS, durationMs = FINISHED_MS)
            }
        }
        if (winner.updatedAtMs == loser.updatedAtMs) {
            merged = merged.copy(queuedAtMs = listOfNotNull(winner.queuedAtMs, loser.queuedAtMs).maxOrNull())
            // Removing keeps the date, so between otherwise equal copies the hidden one is the later change.
            if (loser.hiddenFromContinueWatching) {
                merged = merged.copy(
                    hiddenFromContinueWatching = true,
                    removedAtEpisodeCount = listOfNotNull(winner.removedAtEpisodeCount, loser.removedAtEpisodeCount).maxOrNull()
                )
            }
        }
        return merged
    }

    private const val FINISHED_MS = 3_600_000L

    private val ORDER = Comparator<WatchHistoryEntry> { a, b ->
        when {
            a.manuallyMarkedWatched != b.manuallyMarkedWatched -> if (a.manuallyMarkedWatched) 1 else -1
            a.entryId == b.entryId -> 0
            else -> if (a.sortsBefore(b)) -1 else 1
        }
    }
}

/** Tells the user a series has episodes they haven't seen. */
@Serializable
data class NewEpisodeAlert(
    val seriesId: String,
    val seriesName: String,
    val knownEpisodeCount: Int,
    val latestEpisodeCount: Int,
    val detectedAtMs: Long,
    /** Set when this episode is queued in Up Next; the alert then stays until it is played, marked watched or removed. */
    val episodeId: String? = null
) {
    val newCount: Int get() = (latestEpisodeCount - knownEpisodeCount).coerceAtLeast(0)

    /** Whether the queued episode was played, marked watched or removed, possibly on another device. */
    fun isResolved(entry: WatchHistoryEntry?): Boolean {
        val id = episodeId ?: return false
        if (entry == null || entry.hiddenFromContinueWatching || entry.isEpisodeWatched(id)) return true
        return entry.playableItem.id == id && entry.positionMs >= WatchHistory.RESUME_MIN_MS
    }

    /** Stays out of the way while the user is partway through another episode of the same series. */
    fun isVisible(entry: WatchHistoryEntry?): Boolean {
        val id = episodeId ?: return true
        if (isResolved(entry)) return false
        return entry?.playableItem?.id == id || entry?.isContinueWatchingCandidate != true
    }
}

@Serializable
data class SeriesEpisodeCheck(
    val attemptedAtMs: Long,
    /** Whether the series already counted as watched when its known episode count was recorded. */
    val wasMarkedWatched: Boolean? = null
)

object NewEpisodes {
    sealed interface Review {
        /** A finished series has these unwatched episodes. */
        data class FinishedSeriesHasNew(val episodes: List<StreamItem>) : Review
        /** An unfinished or favourited series has [count] unseen episodes; [queuedEpisodeId] is one already next up. */
        data class Grew(val count: Int, val queuedEpisodeId: String?) : Review
        /** The series was marked watched as a whole, but which episodes that covered isn't recorded yet. */
        data object NeedsWatchedSnapshot : Review
        data object UpToDate : Review
    }

    fun review(
        entry: WatchHistoryEntry?,
        isMarkedWatched: Boolean,
        allEpisodes: List<StreamItem>,
        knownCount: Int?,
        check: SeriesEpisodeCheck? = null,
        alert: NewEpisodeAlert? = null
    ): Review {
        val removedAt = entry?.takeIf { it.hiddenFromContinueWatching }?.removedAtEpisodeCount
        val seen = listOfNotNull(knownCount, removedAt).maxOrNull()
        val growth = seen?.let { (allEpisodes.size - it).coerceAtLeast(0) } ?: 0
        val newest = allEpisodes.takeLast(growth)

        if (entry == null) {
            return when {
                growth == 0 -> Review.UpToDate
                !isMarkedWatched -> Review.Grew(growth, null)
                // A count from before the series was marked can't tell which episodes the user already covered.
                check?.wasMarkedWatched == true -> Review.FinishedSeriesHasNew(newest)
                else -> Review.UpToDate
            }
        }
        if (entry.manuallyMarkedWatched) {
            val covered = entry.markedWatchedEpisodeIds
            if (covered == null || allEpisodes.none { it.id in covered }) return Review.NeedsWatchedSnapshot
            val added = allEpisodes.filter { it.id !in covered }
            return if (added.isEmpty()) Review.UpToDate else Review.FinishedSeriesHasNew(added)
        }
        // A finished row that was never checked comes from an older version that didn't queue the next episode.
        if (entry.isNearlyComplete && !entry.hiddenFromContinueWatching && (isMarkedWatched || growth > 0 || knownCount == null)) {
            val last = allEpisodes.indexOfFirst { it.id == entry.playableItem.id }
            if (last >= 0) {
                val later = allEpisodes.drop(last + 1).filter { !entry.isEpisodeWatched(it.id) }
                if (later.isNotEmpty()) return Review.FinishedSeriesHasNew(later)
            }
            val unwatched = allEpisodes.filter { !entry.isEpisodeWatched(it.id) }
            if (unwatched.isNotEmpty() && unwatched.size <= growth) return Review.FinishedSeriesHasNew(unwatched)
        }
        if (growth == 0) return Review.UpToDate
        val current = entry.playableItem.id
        val currentUnstarted = entry.isQueuedNextEpisode && entry.isContinueWatchingCandidate && entry.positionMs < WatchHistory.RESUME_MIN_MS
        val unseen = newest.filter { !entry.isEpisodeWatched(it.id) && (it.id != current || currentUnstarted) }.mapTo(ArrayList()) { it.id }
        if (currentUnstarted && alert?.episodeId == current && current !in unseen) unseen.add(current)
        if (unseen.isEmpty()) return Review.UpToDate
        return Review.Grew(unseen.size, current.takeIf { it in unseen })
    }

    /** The newest list wins, plus queued episodes only the older list knew about. History decides which are still pending. */
    fun mergeAlerts(
        local: List<NewEpisodeAlert>,
        localUpdatedAtMs: Long,
        remote: List<NewEpisodeAlert>,
        remoteUpdatedAtMs: Long,
        history: List<WatchHistoryEntry>
    ): List<NewEpisodeAlert> {
        fun entryFor(id: String) = history.firstOrNull { it.entryId == "${LibrarySection.SERIES.name}-$id" }
        val remoteIsNewer = remoteUpdatedAtMs > localUpdatedAtMs
        val newer = if (remoteIsNewer) remote else local
        val pending = (if (remoteIsNewer) local else remote)
            .filter { it.episodeId != null && !it.isResolved(entryFor(it.seriesId)) }
            .associateBy { it.seriesId }
        val merged = newer.map { if (it.episodeId == null) it.copy(episodeId = pending[it.seriesId]?.episodeId) else it }
        val listed = newer.mapTo(HashSet()) { it.seriesId }
        return (merged + pending.values.filter { it.seriesId !in listed }).filterNot { it.isResolved(entryFor(it.seriesId)) }
    }

    /**
     * Always includes the most recent series and rotates through the rest so older finished series get a turn.
     * Ordered by longest wait, so a batch cut short by a provider limit still moves the rotation forward.
     */
    fun scanBatch(
        candidateIds: List<String>,
        checks: Map<String, SeriesEpisodeCheck>,
        limit: Int = 6,
        alwaysRecent: Int = 2
    ): List<String> {
        fun longestWaitFirst(ids: List<String>) = ids.sortedBy { checks[it]?.attemptedAtMs ?: Long.MIN_VALUE }
        val recent = candidateIds.take(minOf(alwaysRecent, limit))
        val rotating = longestWaitFirst(candidateIds.drop(recent.size))
        return longestWaitFirst(recent + rotating.take(limit - recent.size))
    }
}
