package com.ozotv.byd.data

import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.MediaInfoDetails
import com.ozotv.byd.model.ProviderCategory
import com.ozotv.byd.model.ProviderProfile
import com.ozotv.byd.model.ProviderSourceType
import com.ozotv.byd.model.SeasonBundle
import com.ozotv.byd.model.SeriesDetails
import com.ozotv.byd.model.StreamItem

/**
 * Legal public demo streams matching OzOTV's Apple TV & iOS DemoCatalog.
 */
object DemoCatalog {

    val demoProvider = ProviderProfile(
        id = "demo-provider",
        name = "OzOTV Demo Streams",
        sourceType = ProviderSourceType.DEMO
    )

    val liveCategories = listOf(ProviderCategory(id = "demo-live", name = "Demo Channels"))
    val movieCategories = listOf(ProviderCategory(id = "demo-movies", name = "Open Cinema"))
    val seriesCategories = listOf(ProviderCategory(id = "demo-series", name = "Blender Shorts"))

    val liveItems = listOf(
        StreamItem(
            id = "demo-live-bipbop",
            name = "Apple BipBop HD (Multi-Track HLS)",
            streamId = "demo-live-bipbop",
            categoryId = "demo-live",
            containerExtension = "m3u8",
            directSource = "https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8",
            genreText = "Live Test · Multi-Track"
        ),
        StreamItem(
            id = "demo-live-16x9",
            name = "Apple Live 16:9 Test Feed",
            streamId = "demo-live-16x9",
            categoryId = "demo-live",
            containerExtension = "m3u8",
            directSource = "https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8",
            genreText = "Live Test · 16:9 HLS"
        )
    )

    val movieItems = listOf(
        StreamItem(
            id = "demo-movie-bbb",
            name = "Big Buck Bunny",
            streamId = "demo-movie-bbb",
            categoryId = "demo-movies",
            containerExtension = "m3u8",
            directSource = "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8",
            artwork = "https://peach.blender.org/wp-content/uploads/bbb-splash.png",
            backdrop = "https://peach.blender.org/wp-content/uploads/bbb-splash.png",
            rating = 8.2,
            releaseYear = 2008,
            genreText = "Animation · Comedy"
        ),
        StreamItem(
            id = "demo-movie-sintel",
            name = "Sintel",
            streamId = "demo-movie-sintel",
            categoryId = "demo-movies",
            containerExtension = "mp4",
            directSource = "https://archive.org/download/Sintel/sintel-2048-surround_512kb.mp4",
            artwork = "https://durian.blender.org/wp-content/uploads/2010/06/05.8b_comp_000272.jpg",
            backdrop = "https://durian.blender.org/wp-content/uploads/2010/06/05.8b_comp_000272.jpg",
            rating = 8.5,
            releaseYear = 2010,
            genreText = "Animation · Fantasy"
        ),
        StreamItem(
            id = "demo-movie-tos",
            name = "Tears of Steel",
            streamId = "demo-movie-tos",
            categoryId = "demo-movies",
            containerExtension = "m3u8",
            directSource = "https://demo.unified-streaming.com/k8s/features/stable/video/tears-of-steel/tears-of-steel.ism/.m3u8",
            artwork = "https://mango.blender.org/wp-content/uploads/2013/05/01_thom_celia_bridge.jpg",
            backdrop = "https://mango.blender.org/wp-content/uploads/2013/05/01_thom_celia_bridge.jpg",
            rating = 7.9,
            releaseYear = 2012,
            genreText = "Sci-Fi · Short"
        )
    )

    val seriesItems = listOf(
        StreamItem(
            id = "demo-series-blender",
            name = "Blender Open Shorts",
            streamId = "demo-series-blender",
            categoryId = "demo-series",
            artwork = "https://orange.blender.org/wp-content/themes/orange/images/media/gallery/s1_proog.jpg",
            backdrop = "https://orange.blender.org/wp-content/themes/orange/images/media/gallery/s1_proog.jpg",
            rating = 8.4,
            releaseYear = 2006,
            genreText = "Animation · Open Source"
        )
    )

    fun itemsBySection(): Map<LibrarySection, List<StreamItem>> = mapOf(
        LibrarySection.LIVE to liveItems,
        LibrarySection.MOVIES to movieItems,
        LibrarySection.SERIES to seriesItems
    )

    fun categoriesBySection(): Map<LibrarySection, List<ProviderCategory>> = mapOf(
        LibrarySection.LIVE to liveCategories,
        LibrarySection.MOVIES to movieCategories,
        LibrarySection.SERIES to seriesCategories
    )

    fun movieDetails(id: String): MediaInfoDetails? = when (id) {
        "demo-movie-bbb" -> MediaInfoDetails(
            title = "Big Buck Bunny",
            plot = "A large, gentle rabbit faces three mischievous forest rodents who disturb his peaceful morning in this Blender Foundation open-source animated film.",
            cast = "Blender Open Movie Project",
            director = "Sacha Goedegebure",
            genre = "Animation · Comedy",
            releaseYear = "2008",
            rating = "8.2",
            duration = "10m",
            artwork = movieItems[0].artwork,
            backdrop = movieItems[0].backdrop
        )
        "demo-movie-sintel" -> MediaInfoDetails(
            title = "Sintel",
            plot = "A lone wanderer searches a rugged fantasy world for a baby dragon she once rescued and named Scales.",
            cast = "Halina Reijn, Thom Hoffman",
            director = "Colin Levy",
            genre = "Animation · Fantasy",
            releaseYear = "2010",
            rating = "8.5",
            duration = "15m",
            artwork = movieItems[1].artwork,
            backdrop = movieItems[1].backdrop
        )
        "demo-movie-tos" -> MediaInfoDetails(
            title = "Tears of Steel",
            plot = "In a futuristic Amsterdam, a group of scientists and warriors gather at the Oude Kerk to stage a crucial event from the past and save the world from destructive robots.",
            cast = "Derek de Lint, Sergio Hasselbaink",
            director = "Ian Hubert",
            genre = "Sci-Fi · Short",
            releaseYear = "2012",
            rating = "7.9",
            duration = "12m",
            artwork = movieItems[2].artwork,
            backdrop = movieItems[2].backdrop
        )
        else -> null
    }

    fun seriesDetails(id: String): SeriesDetails? {
        if (id != "demo-series-blender") return null
        val episodes = listOf(
            StreamItem(
                id = "demo-ep-1",
                name = "E01 · Elephant's Dream",
                streamId = "demo-ep-1",
                categoryId = "demo-series",
                containerExtension = "mp4",
                episodeNumber = 1,
                directSource = "https://archive.org/download/ElephantsDream/ed_1024_512kb.mp4",
                artwork = "https://orange.blender.org/wp-content/themes/orange/images/media/gallery/s1_proog.jpg"
            ),
            StreamItem(
                id = "demo-ep-2",
                name = "E02 · Big Buck Bunny",
                streamId = "demo-ep-2",
                categoryId = "demo-series",
                containerExtension = "m3u8",
                episodeNumber = 2,
                directSource = "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8",
                artwork = "https://peach.blender.org/wp-content/uploads/bbb-splash.png"
            ),
            StreamItem(
                id = "demo-ep-3",
                name = "E03 · Sintel",
                streamId = "demo-ep-3",
                categoryId = "demo-series",
                containerExtension = "mp4",
                episodeNumber = 3,
                directSource = "https://archive.org/download/Sintel/sintel-2048-surround_512kb.mp4",
                artwork = "https://durian.blender.org/wp-content/uploads/2010/06/05.8b_comp_000272.jpg"
            )
        )
        return SeriesDetails(
            seriesId = "demo-series-blender",
            title = "Blender Open Shorts",
            plot = "Curated collection of Blender Foundation open-source animated short films, ready to play instantly during a charging stop.",
            genre = "Animation · Open Source",
            cast = "Blender Studio",
            director = "Blender Foundation",
            releaseYear = "2006–2012",
            rating = "8.4",
            artwork = seriesItems[0].artwork,
            backdrop = seriesItems[0].backdrop,
            seasons = listOf(SeasonBundle(seasonNumber = 1, episodes = episodes))
        )
    }
}
