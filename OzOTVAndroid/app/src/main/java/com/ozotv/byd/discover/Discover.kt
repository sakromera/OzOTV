package com.ozotv.byd.discover

import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.ProfileDataBundle
import com.ozotv.byd.model.ProviderCategory
import com.ozotv.byd.model.StreamItem
import kotlinx.coroutines.ensureActive
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import java.util.Calendar
import kotlin.coroutines.coroutineContext

/** What the user told Discover they like. */
@Serializable
data class TasteProfile(
    val languages: List<String> = emptyList(),
    val genres: List<String> = emptyList(),
    val excludedGenres: List<String> = emptyList(),
    val moods: List<String> = emptyList(),
    /** "all", "recent" (2021 on), "modern" (2010 on) or "classics" (up to 2005). */
    val era: String = "all",
    val minRating: Double = 0.0,
    /** "balanced", "movies" or "series". */
    val contentMix: String = "balanced",
    val lovedIds: Set<String> = emptySet(),
    val dislikedIds: Set<String> = emptySet(),
    val preferencesUpdatedAtMs: Long = 0L,
    val updatedAtMs: Long = 0L,
    /** The profile as another device last sent it, so choices this app doesn't offer are passed back unchanged. */
    val shared: JsonObject? = null
) {
    val hasPreferences: Boolean
        get() = languages.isNotEmpty() || genres.isNotEmpty() || excludedGenres.isNotEmpty() || moods.isNotEmpty() ||
            era != "all" || minRating > 0.0 || contentMix != "balanced"
}

/** Movies, channels and series that providers list once per quality ("Dune 4K", "Dune FHD"). */
data class TitleVersions(val primary: StreamItem, val versions: List<StreamItem>)

object Titles {
    private val prefix = Regex("""^(?:(?:\[[^\]]{1,16}]|\([^)]{1,16}\)|[A-Za-z]{2,4}\s*[:|\-–—])\s*)+""")
    private val quality = Regex(
        """\b(?:8K|4K|UHD|2160P|FHD|FULL\s*HD|1080P|HD|720P|SD|480P|360P|LOW|LQ|HQ|HEVC|H\.?265|H\.?264|X265|X264|HDR10\+?|HDR|DV|DOLBY\s*VISION|ATMOS|60FPS|50FPS|RAW|BACKUP|BK|ALT|VIP|MULTI|SUB|DUB|WEB[\-\s]?DL|BLURAY|WEBRIP)\b""",
        RegexOption.IGNORE_CASE
    )
    private val brackets = Regex("""[\[\]()|]+""")
    private val spaces = Regex("""\s{2,}""")
    private val trailing = Regex("""[|\-–—:•·\s]+$""")
    private val year = Regex("""(?:^|[\s(\[\-|])((?:19[2-9]\d|20[0-3]\d))(?:$|[\s)\]\-|])""")

    private val bracketedYear = Regex("""[(\[](?:19|20)\d\d[)\]]""")

    /** The title without provider prefixes and quality words, so versions of one title compare equal. */
    fun key(name: String): String = cleaned(name).lowercase()

    /** The title as other services know it: also without a year in brackets. */
    fun lookup(name: String): String = cleaned(bracketedYear.replace(name, " "))

    private fun cleaned(name: String): String {
        var text = prefix.replace(name.trim(), "")
        text = quality.replace(text, " ")
        text = brackets.replace(text, " ")
        text = trailing.replace(spaces.replace(text, " ").trim(), "")
        return text.ifEmpty { name.trim() }
    }

    fun qualityRank(name: String): Int {
        val words = name.uppercase().split(' ', '|', '-', '[', ']', '(', ')', '.', ':', '_').toHashSet()
        return when {
            words.any { it in setOf("BACKUP", "BK", "ALT") } -> 1
            words.any { it in setOf("8K", "4K", "UHD", "2160P") } -> 5
            words.any { it in setOf("FHD", "1080P") } || "FULL" in words && "HD" in words -> 4
            words.any { it in setOf("SD", "480P", "360P", "LOW", "LQ") } -> 1
            words.any { it in setOf("HD", "720P", "HEVC", "H265") } -> 3
            else -> 2
        }
    }

    /** Best quality first in each group; groups keep the order of [items]. */
    fun grouped(items: List<StreamItem>): List<TitleVersions> {
        val groups = LinkedHashMap<String, MutableList<StreamItem>>(items.size)
        for (item in items) groups.getOrPut(key(item.name)) { ArrayList(1) }.add(item)
        return groups.values.map { group ->
            if (group.size == 1) return@map TitleVersions(group[0], group)
            val sorted = group.sortedWith(compareByDescending<StreamItem> { qualityRank(it.name) }.thenByDescending { it.artwork != null })
            val first = sorted[0]
            TitleVersions(
                first.copy(
                    artwork = first.artwork ?: sorted.firstNotNullOfOrNull { it.artwork },
                    backdrop = first.backdrop ?: sorted.firstNotNullOfOrNull { it.backdrop },
                    rating = first.rating ?: sorted.firstNotNullOfOrNull { it.rating }
                ),
                sorted
            )
        }
    }

    fun year(text: String): Int? = year.findAll(text).lastOrNull()?.groupValues?.get(1)?.toIntOrNull()
}

data class DiscoverPick(
    val section: LibrarySection,
    val item: StreamItem,
    /** English key for translation, or a category name. */
    val reason: String? = null
) {
    val id: String get() = item.entryId(section)
}

data class DiscoverShelf(val title: String, val picks: List<DiscoverPick>, val isRanked: Boolean = false)

data class DiscoverResult(
    val picked: List<DiscoverPick> = emptyList(),
    val becauseTitle: String? = null,
    val because: List<DiscoverPick> = emptyList(),
    val shelves: List<DiscoverShelf> = emptyList()
)

enum class Vibe(val title: String, internal val genres: List<String>) {
    SURPRISE(/* l10n */ "Surprise Me", emptyList()),
    QUICK(/* l10n */ "Fast & Fun", listOf("comedy", "animation", "kids")),
    MIND(/* l10n */ "Mind-Bender", listOf("scifi", "thriller")),
    ADRENALINE(/* l10n */ "High-Octane", listOf("action", "thriller")),
    ACCLAIMED(/* l10n */ "★ 7.5+ Acclaimed", emptyList()),
    ARABIC(/* l10n */ "Arabic", emptyList())
}

/** Picks titles on the device from the provider's list, the user's taste and what they watched. Nothing is sent anywhere. */
object Discover {
    val languages = listOf(
        "en" to /* l10n */ "English", "ar" to /* l10n */ "Arabic", "tr" to /* l10n */ "Turkish", "fr" to /* l10n */ "French", "es" to /* l10n */ "Spanish", "de" to /* l10n */ "German",
        "ko" to /* l10n */ "Korean & Asian", "hi" to /* l10n */ "Hindi & Bollywood"
    )
    val genres = listOf(
        "action" to /* l10n */ "Action & Adventure", "drama" to /* l10n */ "Drama", "comedy" to /* l10n */ "Comedy", "thriller" to /* l10n */ "Thriller & Crime",
        "scifi" to /* l10n */ "Sci-Fi & Fantasy", "horror" to /* l10n */ "Horror", "documentary" to /* l10n */ "Documentary", "romance" to /* l10n */ "Romance",
        "animation" to /* l10n */ "Animation & Anime", "kids" to /* l10n */ "Kids & Family"
    )
    val moods = listOf(
        "smart" to /* l10n */ "Smart & Mind-Bending", "adrenaline" to /* l10n */ "Fast & Adrenaline", "gritty" to /* l10n */ "Dark & Gritty",
        "feelgood" to /* l10n */ "Cozy & Feel-Good", "epic" to /* l10n */ "Epic Cinema", "truestory" to /* l10n */ "True Stories"
    )
    private const val SHELF_SIZE = 16

    /** Entry IDs that Discover never shows. */
    fun hiddenIds(data: ProfileDataBundle): Set<String> = data.dismissedIds + data.watchedIds + data.taste.dislikedIds

    private class Candidate(
        val section: LibrarySection, val item: StreamItem, val categoryName: String, val text: String, val key: String,
        val year: Int?, val language: String?
    ) {
        var score = 0.0
        var reason: String? = null
        val rating get() = item.rating ?: 0.0
        fun pick(reason: String? = this.reason) = DiscoverPick(section, item, reason)
    }

    suspend fun build(
        items: Map<LibrarySection, List<StreamItem>>,
        categories: Map<LibrarySection, List<ProviderCategory>>,
        data: ProfileDataBundle,
        isAdult: (String) -> Boolean
    ): DiscoverResult {
        val taste = data.taste
        val candidates = candidates(items, categories, data, isAdult)
        val signals = Signals(items, categories, data)
        val thisYear = Calendar.getInstance().get(Calendar.YEAR)
        val sparse = candidates.groupBy { it.language }.filterValues { all -> all.count { it.rating > 0 } < all.size * 0.35 }.keys
        for (candidate in candidates) score(candidate, taste, signals, thisYear, candidate.language in sparse)

        val needsMatch = taste.languages.isNotEmpty() || taste.genres.isNotEmpty() || taste.moods.isNotEmpty()
        val ranked = candidates.filter { !needsMatch || it.reason != null || taste.languages.isNotEmpty() }.sortedByDescending { it.score }
        val picked = when (taste.contentMix) {
            "movies" -> ranked.filter { it.section == LibrarySection.MOVIES }
            "series" -> ranked.filter { it.section == LibrarySection.SERIES }
            else -> {
                val (movies, series) = ranked.partition { it.section == LibrarySection.MOVIES }
                movies.zipLongest(series)
            }
        }.varied(taste.languages, SHELF_SIZE, perCategory = 2).map { it.pick() }
        val shown = picked.mapTo(HashSet()) { it.id }

        val source = signals.latest
        val because = if (source == null) emptyList() else candidates
            .filter { it.section == source.section && it.item.entryId(it.section) !in shown && signals.similarity(it.item, it.text) > 0 }
            .sortedByDescending { signals.similarity(it.item, it.text) * 20 + it.score }
            .varied(emptyList(), SHELF_SIZE).map { it.pick(null) }

        fun shelf(title: String, isRanked: Boolean = false, size: Int = SHELF_SIZE, from: List<Candidate>, order: Comparator<Candidate>) =
            DiscoverShelf(title, from.sortedWith(order).varied(taste.languages, size).map { it.pick(null) }, isRanked).takeIf { it.picks.size >= 4 }
        val byRating = compareByDescending<Candidate> { it.rating }.thenByDescending { it.year ?: 0 }
        val top = compareByDescending<Candidate> { c ->
            c.rating * 10 + (if (c.item.artwork != null) 12 else 0) + (if (c.item.backdrop != null) 6 else 0) +
                (c.year?.let { if (it >= thisYear - 1) 18 else if (it >= thisYear - 3) 10 else 0 } ?: 0)
        }
        return DiscoverResult(
            picked = picked, becauseTitle = source?.item?.name.takeIf { because.size >= 4 }, because = because.takeIf { it.size >= 4 }.orEmpty(),
            shelves = listOfNotNull(
                shelf(/* l10n */ "Top 10 Movies", true, 10, candidates.filter { it.section == LibrarySection.MOVIES }, top),
                shelf(/* l10n */ "Top 10 Series", true, 10, candidates.filter { it.section == LibrarySection.SERIES }, top),
                shelf(
                    /* l10n */ "New & Trending Releases", from = candidates.filter { (it.year ?: 0) >= thisYear - 1 },
                    order = compareByDescending<Candidate> { it.item.addedTimestamp ?: 0L }.thenByDescending { it.rating }
                ),
                shelf(/* l10n */ "Critically Acclaimed ★ 8.0+", from = candidates.filter { it.rating >= 8.0 }, order = byRating),
                shelf(/* l10n */ "4K & Dolby Cinema", from = candidates.filter { Titles.qualityRank("${it.item.name} ${it.categoryName}") == 5 }, order = byRating),
                shelf(
                    /* l10n */ "Edge-of-Your-Seat Thrillers & Sci-Fi",
                    from = candidates.filter { genre(it.text, listOf("scifi", "thriller", "action")) != null }, order = byRating
                )
            )
        )
    }

    /** A random strong match, or null when nothing fits. [excluding] holds entry IDs already offered. */
    suspend fun playSomething(
        items: Map<LibrarySection, List<StreamItem>>,
        categories: Map<LibrarySection, List<ProviderCategory>>,
        data: ProfileDataBundle,
        vibe: Vibe,
        excluding: Set<String>,
        isAdult: (String) -> Boolean
    ): DiscoverPick? {
        val movies = mapOf(LibrarySection.MOVIES to items[LibrarySection.MOVIES].orEmpty())
        val seen = data.watchHistory.map { it.entryId } + data.favourites.map { it.entryId } + data.watchLater.map { it.entryId } + data.taste.lovedIds
        val excluded = data.copy(dismissedIds = data.dismissedIds + seen + excluding)
        val candidates = candidates(movies, categories, excluded, isAdult).filter { candidate ->
            when (vibe) {
                Vibe.SURPRISE -> true
                Vibe.ACCLAIMED -> candidate.rating >= 7.5
                Vibe.ARABIC -> (candidate.language ?: language(candidate.item.name, candidate.categoryName)) == "ar"
                else -> genre(candidate.text, vibe.genres) != null
            }
        }
        val signals = Signals(items, categories, data)
        val thisYear = Calendar.getInstance().get(Calendar.YEAR)
        for (candidate in candidates) score(candidate, data.taste, signals, thisYear, false)
        return candidates.sortedByDescending { it.score }.take(24).randomOrNull()?.pick()
    }

    private suspend fun candidates(
        items: Map<LibrarySection, List<StreamItem>>,
        categories: Map<LibrarySection, List<ProviderCategory>>,
        data: ProfileDataBundle,
        isAdult: (String) -> Boolean
    ): List<Candidate> {
        val taste = data.taste
        val hidden = hiddenIds(data)
        val result = ArrayList<Candidate>()
        for (section in listOf(LibrarySection.MOVIES, LibrarySection.SERIES)) {
            val names = categories[section].orEmpty().associate { it.id to it.name }
            val blocked = names.filterValues(isAdult).keys
            val years = names.mapValues { Titles.year(it.value) }
            val all = items[section].orEmpty()
            // A hidden title is usually listed again in another quality, under another ID.
            val hiddenKeys = all.filter { it.entryId(section) in hidden }.mapTo(HashSet()) { Titles.key(it.name) }
            val best = LinkedHashMap<String, Candidate>()
            for ((index, item) in all.withIndex()) {
                if (index % 500 == 0) coroutineContext.ensureActive()
                if (item.categoryId in blocked || item.entryId(section) in hidden || isAdult(item.name)) continue
                val rating = item.rating ?: 0.0
                if (taste.minRating > 0 && rating > 0 && rating < taste.minRating) continue
                val year = item.releaseYear ?: Titles.year(item.name) ?: item.categoryId?.let(years::get)
                if (!matchesEra(year, taste.era)) continue
                val category = item.categoryId?.let(names::get).orEmpty()
                val text = "$category ${item.name} ${item.genreText.orEmpty()}".lowercase()
                if (taste.excludedGenres.isNotEmpty() && genre(text, taste.excludedGenres) != null) continue
                val language = if (taste.languages.isEmpty()) null else language(item.name, category)
                if (taste.languages.isNotEmpty() && language !in taste.languages) continue
                val key = Titles.key(item.name)
                if (key in hiddenKeys) continue
                val existing = best[key]
                if (existing == null || Titles.qualityRank(item.name) > Titles.qualityRank(existing.item.name)) {
                    val merged = if (existing == null) item else item.copy(
                        artwork = item.artwork ?: existing.item.artwork, rating = item.rating ?: existing.item.rating
                    )
                    best[key] = Candidate(section, merged, category, text, key, year, language)
                }
            }
            result += best.values
        }
        return result
    }

    /** What the user's history and favourites say about them. */
    private class Signals(
        items: Map<LibrarySection, List<StreamItem>>, categories: Map<LibrarySection, List<ProviderCategory>>, data: ProfileDataBundle
    ) {
        private val names = categories.mapValues { (_, all) -> all.associate { it.id to it.name.lowercase() } }
        val categoryWeights = HashMap<String, Int>()
        val favouriteCategories = HashSet<String>()
        val latest = data.watchHistory.filter { it.section != LibrarySection.LIVE }.maxByOrNull { it.updatedAtMs }
        private val latestText = latest?.let { "${names[it.section]?.get(it.item.categoryId).orEmpty()} ${it.item.name} ${it.item.genreText.orEmpty()}".lowercase() }
        private val latestGenres = latestText?.let { text -> genres.map { it.first }.filter { genre(text, listOf(it)) != null } }.orEmpty()

        init {
            fun add(section: LibrarySection, item: StreamItem, weight: Int) {
                item.categoryId?.let { categoryWeights.merge("${section.name}-$it", weight, Int::plus) }
            }
            data.watchHistory.take(30).forEach { add(it.section, it.item, 8) }
            data.favourites.forEach { saved ->
                add(saved.section, saved.item, 14)
                saved.item.categoryId?.let { favouriteCategories += "${saved.section.name}-$it" }
            }
            if (data.taste.lovedIds.isNotEmpty()) for (section in listOf(LibrarySection.MOVIES, LibrarySection.SERIES)) {
                items[section].orEmpty().forEach { if (it.entryId(section) in data.taste.lovedIds) add(section, it, 18) }
            }
        }

        fun similarity(item: StreamItem, text: String): Int {
            val source = latest ?: return 0
            if (Titles.key(item.name) == Titles.key(source.item.name)) return 0
            return (if (item.categoryId != null && item.categoryId == source.item.categoryId) 1 else 0) +
                latestGenres.count { genre(text, listOf(it)) != null }
        }
    }

    private fun score(candidate: Candidate, taste: TasteProfile, signals: Signals, thisYear: Int, isSparselyRated: Boolean) {
        var score = 0.0
        var reason: String? = null
        genre(candidate.text, taste.genres)?.let { id -> score += 28; reason = genres.first { it.first == id }.second }
        taste.moods.firstOrNull { mood -> DiscoverKeywords.moods[mood].orEmpty().any(candidate.text::contains) }?.let { id ->
            score += 18
            reason = reason ?: moods.firstOrNull { it.first == id }?.second
        }
        val category = "${candidate.section.name}-${candidate.item.categoryId}"
        signals.categoryWeights[category]?.let { weight ->
            score += minOf(weight, 38)
            reason = reason ?: if (category in signals.favouriteCategories) /* l10n */ "Similar to Favourites" else candidate.categoryName.ifEmpty { null }
        }
        val rating = candidate.rating
        score += when {
            rating >= 8 -> 24
            rating >= 7 -> 17
            rating >= 6 -> 8
            rating > 0 && rating < 5.5 -> -10
            // Some languages are rarely rated, which shouldn't count against them.
            rating == 0.0 && isSparselyRated -> 14
            else -> 0
        }
        if ((candidate.year ?: 0) >= thisYear - 2) score += 10
        if (candidate.item.artwork != null) score += 4
        candidate.score = score
        candidate.reason = reason
    }

    /** Shares places equally between the chosen languages and limits how many come from one category. */
    private fun List<Candidate>.varied(languages: List<String>, limit: Int, perCategory: Int = Int.MAX_VALUE): List<Candidate> {
        val queues = if (languages.size < 2) listOf(this) else languages.map { code -> filter { it.language == code } }
        val counts = HashMap<String, Int>()
        val result = ArrayList<Candidate>(limit)
        val skipped = queues.map { ArrayList<Candidate>() }
        fun take(from: List<Iterator<Candidate>>, isCapped: Boolean) {
            while (result.size < limit && from.any { it.hasNext() }) {
                for ((index, iterator) in from.withIndex()) {
                    while (iterator.hasNext() && result.size < limit) {
                        val next = iterator.next()
                        val category = "${next.section}-${next.item.categoryId}"
                        if (!isCapped || (counts[category] ?: 0) < perCategory) {
                            counts.merge(category, 1, Int::plus)
                            result += next
                            break
                        }
                        skipped[index] += next
                    }
                }
            }
        }
        take(queues.map { it.iterator() }, isCapped = true)
        // A language may only have one or two categories; its share still has to be filled.
        take(skipped.map { it.toList().iterator() }, isCapped = false)
        return result
    }

    private fun List<Candidate>.zipLongest(other: List<Candidate>): List<Candidate> =
        (0 until maxOf(size, other.size)).flatMap { listOfNotNull(getOrNull(it), other.getOrNull(it)) }

    private fun matchesEra(year: Int?, era: String) = when (era) {
        "recent" -> year != null && year >= 2021
        "modern" -> year != null && year >= 2010
        "classics" -> year != null && year <= 2005
        else -> true
    }

    internal fun genre(lowerText: String, wanted: List<String>): String? =
        wanted.firstOrNull { id -> DiscoverKeywords.genres[id].orEmpty().any(lowerText::contains) }

    /** Separates real Arabic titles from foreign ones in Arabic-named categories ("افلام اجنبي مترجمة"). */
    internal fun language(title: String, category: String): String? {
        val lowerCategory = " ${category.lowercase()} "
        val text = "$lowerCategory${title.lowercase()} "
        fun matches(code: String) = DiscoverKeywords.languages[code].orEmpty().any(text::contains)
        for (code in listOf("hi", "tr", "ko", "fr", "es", "de", "ar")) if (matches(code)) return code
        script(title)?.let { return it }
        if (DiscoverKeywords.arabicLabelsForForeignTitles.any(lowerCategory::contains)) return "en"
        if (matches("en") || DiscoverKeywords.englishStudios.any(text::contains)) return "en"
        script(category)?.let { return it }
        return if (title.any { it in 'a'..'z' || it in 'A'..'Z' }) "en" else null
    }

    private fun script(text: String): String? {
        var arabic = 0
        var asian = 0
        var hindi = 0
        var latin = 0
        for (c in text) when (c.code) {
            in 0x0600..0x06FF, in 0x0750..0x077F, in 0x08A0..0x08FF, in 0xFB50..0xFDFF, in 0xFE70..0xFEFF -> arabic++
            in 0xAC00..0xD7AF, in 0x3040..0x30FF, in 0x4E00..0x9FFF -> asian++
            in 0x0900..0x097F -> hindi++
            in 0x41..0x5A, in 0x61..0x7A -> latin++
        }
        return when {
            arabic >= 2 && arabic >= latin / 2 -> "ar"
            asian >= 2 -> "ko"
            hindi >= 2 -> "hi"
            else -> null
        }
    }
}
