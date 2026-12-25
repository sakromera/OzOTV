package com.ozotv.byd

import com.ozotv.byd.discover.Discover
import com.ozotv.byd.discover.TasteProfile
import com.ozotv.byd.discover.Titles
import com.ozotv.byd.discover.Vibe
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.ProfileDataBundle
import com.ozotv.byd.model.ProviderCategory
import com.ozotv.byd.model.StreamItem
import com.ozotv.byd.model.WatchHistory
import com.ozotv.byd.state.OzOTVUiState
import com.ozotv.byd.ui.screens.previewArtwork
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class DiscoverTest {
    private val categories = mapOf(
        LibrarySection.MOVIES to listOf(
            ProviderCategory("1", "EN | Action 4K"), ProviderCategory("2", "افلام عربي"), ProviderCategory("3", "EN | Horror"), ProviderCategory("4", "XXX Adults")
        )
    )

    private fun movie(id: Int, name: String, category: Int, rating: Double? = 7.0, year: Int? = 2020) =
        StreamItem(id = "$id", name = name, streamId = "$id", categoryId = "$category", rating = rating, releaseYear = year, artwork = "https://img/$id")

    private val movies = (1..12).map { movie(it, "Action Hero $it", 1) } +
        (21..32).map { movie(it, "فيلم رقم $it", 2, rating = null) } +
        (41..70).map { movie(it, "Dark House $it", 3, rating = 9.0) } + movie(99, "Late Night", 4, rating = 10.0)

    private fun build(data: ProfileDataBundle, items: List<StreamItem> = movies) = runBlocking {
        Discover.build(mapOf(LibrarySection.MOVIES to items), categories, data) { "xxx" in it.lowercase() }
    }

    @Test
    fun sharesPicksBetweenLanguagesAndHonoursBlockedGenres() {
        val result = build(ProfileDataBundle(taste = TasteProfile(languages = listOf("en", "ar"), excludedGenres = listOf("horror"))))
        val ids = result.picked.map { it.item.id.toInt() }
        assertEquals(16, ids.size)
        assertEquals(8, ids.count { it in 1..12 })
        assertEquals(8, ids.count { it in 21..32 })
        val everywhere = result.shelves.flatMap { it.picks }.map { it.item.id.toInt() } + ids
        assertTrue(everywhere.none { it in 41..70 || it == 99 })
    }

    @Test
    fun hidesEveryVersionOfARejectedTitle() {
        val items = listOf(movie(1, "EN - Dune (2021) 4K", 1), movie(2, "Dune (2021) FHD", 1), movie(3, "Arrival (2016) HD", 1), movie(4, "Arrival (2016) SD", 1)) + movies.drop(4)
        val before = build(ProfileDataBundle(), items).picked.map { it.item.id }
        assertTrue("2" !in before && "4" !in before)
        val after = build(ProfileDataBundle(dismissedIds = setOf("MOVIES-2")), items)
        assertTrue((after.picked + after.shelves.flatMap { it.picks }).none { it.item.id == "1" || it.item.id == "2" })
    }

    @Test
    fun suggestsTitlesLikeTheLastOneWatched() {
        val data = ProfileDataBundle(watchHistory = WatchHistory.recordStart(emptyList(), LibrarySection.MOVIES, movies.first { it.id == "41" }))
        val result = build(data)
        assertEquals("Dark House 41", result.becauseTitle)
        assertTrue(result.because.all { it.item.id.toInt() in 42..70 })
        assertTrue(result.because.none { it.item.id == "41" })
    }

    @Test
    fun playSomethingSkipsWhatWasAlreadyOffered() = runBlocking {
        val items = mapOf(LibrarySection.MOVIES to movies)
        val offered = HashSet<String>()
        repeat(30) {
            val pick = Discover.playSomething(items, categories, ProfileDataBundle(), Vibe.ACCLAIMED, offered) { "xxx" in it.lowercase() }!!
            assertTrue(pick.item.id.toInt() in 41..70 && offered.add(pick.id))
        }
        assertNull(Discover.playSomething(items, categories, ProfileDataBundle(), Vibe.ACCLAIMED, offered) { "xxx" in it.lowercase() })
    }

    @Test
    fun groupsQualityVersions() {
        assertEquals(Titles.key("EN| Dune 4K HDR"), Titles.key("[VIP] Dune FHD"))
        assertFalse(Titles.key("Dune 2") == Titles.key("Dune"))
        val groups = Titles.grouped(listOf(movie(1, "beIN 1 HD", 1), movie(2, "beIN 2 HD", 1), movie(3, "beIN 1 4K", 1), movie(4, "beIN 1 Backup", 1)))
        assertEquals(listOf(listOf("3", "1", "4"), listOf("2")), groups.map { g -> g.versions.map { it.id } })
        assertEquals("ar", Discover.language("فيلم", "TOP 2024"))
        assertEquals("en", Discover.language("Dune", "افلام اجنبي مترجمة"))
        assertEquals("tr", Discover.language("Kara Sevda", "مسلسلات تركية مدبلجة"))
    }

    @Test
    fun categoryTilesShowThreeDifferentImages() {
        val items = listOf(null, "", "a", "a", "b", "c", "d").mapIndexed { i, art -> movie(i, "M$i", 1).copy(artwork = art) }
        assertEquals(listOf("a", "b", "c"), previewArtwork(items))
        assertEquals(emptyList<String>(), previewArtwork(items.take(2)))
    }

    @Test
    fun titlesWithoutAListedCategoryStayBrowsableAndCanBeHidden() {
        val listed = movie(1, "Listed", 1)
        val unlisted = movie(2, "Unlisted", 99)
        val none = movie(3, "None", 1).copy(categoryId = null)
        val items = listOf(listed, unlisted, none)
        val known = listOf(ProviderCategory("1", "Action"))
        assertEquals(mapOf("1" to listOf(listed), "" to listOf(unlisted, none)), OzOTVUiState.byCategory(items, known))

        val state = OzOTVUiState(
            visibleItems = mapOf(LibrarySection.MOVIES to items),
            visibleCategories = mapOf(LibrarySection.MOVIES to known + OzOTVUiState.UNCATEGORIZED),
            profileData = ProfileDataBundle(hiddenCategories = setOf("MOVIES-"))
        )
        assertEquals(known, state.filteredCategories(LibrarySection.MOVIES))
        assertEquals(listOf(listed), state.filteredItems(LibrarySection.MOVIES))
        // The provider's category list failed to load.
        val withoutCategories = state.copy(visibleItems = mapOf(LibrarySection.MOVIES to items.toList()), visibleCategories = emptyMap())
        assertEquals(items, withoutCategories.filteredItems(LibrarySection.MOVIES))
    }
}
