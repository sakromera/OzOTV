package com.ozotv.byd.data

import android.util.Base64
import android.util.JsonReader
import android.util.JsonToken
import com.ozotv.byd.model.AccountInfo
import com.ozotv.byd.model.EpgProgram
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.MediaInfoDetails
import com.ozotv.byd.model.ProviderCategory
import com.ozotv.byd.model.ProviderProfile
import com.ozotv.byd.model.ProviderSourceType
import com.ozotv.byd.model.SeasonBundle
import com.ozotv.byd.model.SeriesDetails
import com.ozotv.byd.model.StreamItem
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.isActive
import kotlinx.coroutines.job
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.longOrNull
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import com.ozotv.byd.guide.TvGuide
import com.ozotv.byd.guide.XmltvParser
import java.io.IOException
import java.io.InputStream
import java.io.InputStreamReader
import java.util.concurrent.TimeUnit

data class LoadedLibraryPayload(
    val items: Map<LibrarySection, List<StreamItem>>,
    val categories: Map<LibrarySection, List<ProviderCategory>>,
    val accountInfo: AccountInfo? = null,
    val embeddedEpgUrl: String? = null
)

object XtreamUrlResolver {
    private val tmdbHashRegex = Regex("""^/[A-Za-z0-9]{20,40}\.(?:jpg|jpeg|png|webp)$""", RegexOption.IGNORE_CASE)
    private val yearRegex = Regex("""\b(19[3-9]\d|20[0-3]\d)\b""")

    fun normalizeServer(raw: String): String {
        val trimmed = raw.trim().trimEnd('/')
        if (trimmed.isEmpty()) return trimmed
        return if (trimmed.startsWith("http://", true) || trimmed.startsWith("https://", true)) {
            trimmed
        } else {
            "http://$trimmed"
        }
    }

    fun resolvePlaybackUrl(
        item: StreamItem,
        section: LibrarySection,
        provider: ProviderProfile
    ): String? {
        if (!item.directSource.isNullOrBlank()) return item.directSource
        if (provider.sourceType != ProviderSourceType.XTREAM) return null
        val id = item.streamId?.takeIf { it.isNotBlank() } ?: return null
        val base = normalizeServer(provider.server)
        val parsedBase = base.toHttpUrlOrNull() ?: return null

        val folder = when (section) {
            LibrarySection.LIVE -> "live"
            LibrarySection.MOVIES -> "movie"
            LibrarySection.SERIES -> "series"
        }
        val ext = when (section) {
            LibrarySection.LIVE -> item.containerExtension?.takeIf { it.isNotBlank() } ?: "ts"
            LibrarySection.MOVIES, LibrarySection.SERIES -> item.containerExtension?.takeIf { it.isNotBlank() } ?: "mp4"
        }
        return parsedBase.newBuilder()
            .addPathSegment(folder)
            .addPathSegment(provider.username.trim())
            .addPathSegment(provider.password.trim())
            .addPathSegment("$id.$ext")
            .build()
            .toString()
    }

    fun resolveXtreamLiveHlsFallback(item: StreamItem, provider: ProviderProfile): String? {
        if (provider.sourceType != ProviderSourceType.XTREAM || !item.directSource.isNullOrBlank() ||
            item.containerExtension.equals("m3u8", ignoreCase = true)
        ) return null
        return resolvePlaybackUrl(item.copy(containerExtension = "m3u8"), LibrarySection.LIVE, provider)
    }

    fun parseArtworkUrl(raw: String?, isBackdrop: Boolean = false): String? {
        val trimmed = raw?.trim() ?: return null
        if (trimmed.isEmpty() || trimmed.equals("n/a", true) || trimmed.equals("null", true) || trimmed == "0") {
            return null
        }
        if (tmdbHashRegex.matches(trimmed)) {
            val size = if (isBackdrop) "w780" else "w500"
            return "https://image.tmdb.org/t/p/$size$trimmed"
        }
        return trimmed.takeIf { it.startsWith("http://", true) || it.startsWith("https://", true) }
    }

    fun parseYear(raw: String?): Int? {
        val trimmed = raw?.trim() ?: return null
        if (trimmed.isEmpty()) return null
        val direct = trimmed.toIntOrNull()
        if (direct != null && direct in 1920..2035) return direct
        val prefix4 = trimmed.take(4).toIntOrNull()
        if (prefix4 != null && prefix4 in 1920..2035) return prefix4
        return yearRegex.find(trimmed)?.groupValues?.getOrNull(1)?.toIntOrNull()
    }
}

class XtreamClient(
    private val httpClient: OkHttpClient = sharedHttpClient
) {
    private val json = Json {
        ignoreUnknownKeys = true
        isLenient = true
    }

    companion object {
        const val USER_AGENT = "OzOTV/2.1 (Android)"

        val sharedHttpClient: OkHttpClient by lazy {
            OkHttpClient.Builder()
                .connectTimeout(18, TimeUnit.SECONDS)
                .readTimeout(45, TimeUnit.SECONDS)
                .followRedirects(true)
                .followSslRedirects(true)
                .addNetworkInterceptor { chain ->
                    val request = chain.request()
                    val response = chain.proceed(request)
                    if (request.isHttps && response.isRedirect) {
                        val location = response.header("Location")?.trim()
                        if (location != null && location.startsWith("http://", ignoreCase = true)) {
                            response.close()
                            throw IOException("Blocked insecure HTTPS-to-HTTP redirect")
                        }
                    }
                    response
                }
                .build()
        }
    }

    suspend fun loadLibrary(provider: ProviderProfile): LoadedLibraryPayload = withContext(Dispatchers.IO) {
        when (provider.sourceType) {
            ProviderSourceType.DEMO -> LoadedLibraryPayload(
                items = DemoCatalog.itemsBySection(),
                categories = DemoCatalog.categoriesBySection()
            )
            ProviderSourceType.M3U -> loadM3U(provider.m3uUrl)
            ProviderSourceType.XTREAM -> loadXtream(provider)
        }
    }

    private suspend fun loadM3U(url: String): LoadedLibraryPayload {
        val parsed = executeStream(url) { stream ->
            M3UParser.parse(stream.bufferedReader(Charsets.UTF_8))
        }
        // Reject non-playlist responses (e.g. 200 OK HTML login/error pages) while staying 100% streaming and supporting lowercase/URL-only playlists.
        if (parsed.live.isEmpty() && parsed.movies.isEmpty() && parsed.series.isEmpty()) {
            throw IOException("Playlist contains no playable streams")
        }
        return LoadedLibraryPayload(
            items = mapOf(
                LibrarySection.LIVE to parsed.live,
                LibrarySection.MOVIES to parsed.movies,
                LibrarySection.SERIES to parsed.series
            ),
            categories = mapOf(
                LibrarySection.LIVE to parsed.liveCategories,
                LibrarySection.MOVIES to parsed.movieCategories,
                LibrarySection.SERIES to parsed.seriesCategories
            ),
            embeddedEpgUrl = parsed.embeddedEpgUrl
        )
    }

    private suspend fun loadXtream(provider: ProviderProfile): LoadedLibraryPayload = coroutineScope {
        // Validate credentials before committing any catalog so 200 OK auth failures roll back instead of clearing the library.
        val accountInfo = fetchAccountInfo(provider)
        val liveCatsDeferred = async { fetchCategoriesStreaming(provider, "get_live_categories") }
        val movieCatsDeferred = async { fetchCategoriesStreaming(provider, "get_vod_categories") }
        val seriesCatsDeferred = async { fetchCategoriesStreaming(provider, "get_series_categories") }

        // Stream-parse the 3 potentially huge catalogs sequentially to keep peak heap low on BYD head units.
        val liveItems = fetchStreamsStreaming(provider, "get_live_streams")
        val movieItems = fetchStreamsStreaming(provider, "get_vod_streams")
        val seriesItems = fetchStreamsStreaming(provider, "get_series")

        LoadedLibraryPayload(
            items = mapOf(
                LibrarySection.LIVE to liveItems,
                LibrarySection.MOVIES to movieItems,
                LibrarySection.SERIES to seriesItems
            ),
            categories = mapOf(
                LibrarySection.LIVE to liveCatsDeferred.await(),
                LibrarySection.MOVIES to movieCatsDeferred.await(),
                LibrarySection.SERIES to seriesCatsDeferred.await()
            ),
            accountInfo = accountInfo
        )
    }

    suspend fun fetchMovieDetails(provider: ProviderProfile, item: StreamItem): MediaInfoDetails? =
        withContext(Dispatchers.IO) {
            if (provider.sourceType == ProviderSourceType.DEMO) {
                return@withContext DemoCatalog.movieDetails(item.id)
            }
            if (provider.sourceType != ProviderSourceType.XTREAM) return@withContext null
            val vodId = item.streamId ?: item.id
            val url = buildApiUrl(provider, "get_vod_info", mapOf("vod_id" to vodId)) ?: return@withContext null
            val root = runCatching { json.parseToJsonElement(fetchText(url)).jsonObject }.getOrNull() ?: return@withContext null
            val info = root["info"] as? JsonObject ?: return@withContext null
            MediaInfoDetails(
                title = info.str("name") ?: info.str("o_name") ?: item.name,
                plot = info.str("plot") ?: info.str("description"),
                cast = info.str("cast") ?: info.str("actors"),
                director = info.str("director"),
                genre = info.str("genre") ?: item.genreText,
                releaseYear = info.str("releasedate") ?: info.str("release_date") ?: item.releaseYear?.toString(),
                rating = info.str("rating") ?: item.rating?.let { String.format("%.1f", it) },
                duration = info.str("duration"),
                artwork = XtreamUrlResolver.parseArtworkUrl(info.str("movie_image") ?: info.str("cover_big")) ?: item.artwork,
                backdrop = firstBackdrop(info["backdrop_path"]) ?: item.backdrop
            )
        }

    suspend fun fetchSeriesDetails(provider: ProviderProfile, item: StreamItem): SeriesDetails? =
        withContext(Dispatchers.IO) {
            if (provider.sourceType == ProviderSourceType.DEMO) {
                return@withContext DemoCatalog.seriesDetails(item.id)
            }
            if (provider.sourceType != ProviderSourceType.XTREAM) return@withContext null
            val seriesId = item.streamId ?: item.id
            val url = buildApiUrl(provider, "get_series_info", mapOf("series_id" to seriesId)) ?: return@withContext null
            val root = runCatching { json.parseToJsonElement(fetchText(url)).jsonObject }.getOrNull() ?: return@withContext null
            val info = root["info"] as? JsonObject
            val episodesElement = root["episodes"]
            val seasons = parseSeasons(episodesElement, item.categoryId, item.artwork)

            SeriesDetails(
                seriesId = seriesId,
                title = info?.str("name") ?: item.name,
                plot = info?.str("plot") ?: info?.str("description"),
                genre = info?.str("genre") ?: item.genreText,
                cast = info?.str("cast"),
                director = info?.str("director"),
                releaseYear = info?.str("releaseDate") ?: info?.str("release_date") ?: item.releaseYear?.toString(),
                rating = info?.str("rating") ?: item.rating?.let { String.format("%.1f", it) },
                artwork = XtreamUrlResolver.parseArtworkUrl(info?.str("cover")) ?: item.artwork,
                backdrop = firstBackdrop(info?.get("backdrop_path")) ?: item.backdrop,
                seasons = seasons
            )
        }

    suspend fun fetchShortEpg(provider: ProviderProfile, item: StreamItem): List<EpgProgram> =
        withContext(Dispatchers.IO) {
            if (provider.sourceType != ProviderSourceType.XTREAM) return@withContext emptyList()
            val streamId = item.streamId ?: return@withContext emptyList()
            val url = buildApiUrl(provider, "get_short_epg", mapOf("stream_id" to streamId, "limit" to "6"))
                ?: return@withContext emptyList()
            val root = runCatching { json.parseToJsonElement(fetchText(url)).jsonObject }.getOrNull()
                ?: return@withContext emptyList()
            val listings = root["epg_listings"] as? JsonArray ?: return@withContext emptyList()
            listings.mapNotNull { el ->
                val obj = el as? JsonObject ?: return@mapNotNull null
                val startRaw = obj.longVal("start_timestamp") ?: return@mapNotNull null
                val endRaw = obj.longVal("stop_timestamp") ?: return@mapNotNull null
                val startSec = if (startRaw > 10_000_000_000L) startRaw / 1000L else startRaw
                val endSec = if (endRaw > 10_000_000_000L) endRaw / 1000L else endRaw
                val title = decodeMaybeBase64(obj.str("title").orEmpty()).ifBlank { return@mapNotNull null }
                val desc = obj.str("description")?.let { decodeMaybeBase64(it) }?.ifBlank { null }
                EpgProgram(
                    id = obj.str("id") ?: "$streamId-$startSec",
                    title = title,
                    description = desc,
                    startEpochSec = startSec,
                    endEpochSec = endSec
                )
            }
        }

    private suspend fun fetchAccountInfo(provider: ProviderProfile): AccountInfo? {
        val url = buildApiUrl(provider, action = null) ?: throw IOException("Invalid Xtream server URL")
        val root = json.parseToJsonElement(fetchText(url)).jsonObject
        val userInfo = root["user_info"] as? JsonObject ?: throw IOException("Invalid Xtream account response")
        if (userInfo.intVal("auth") == 0) {
            throw IOException("Provider authentication failed")
        }
        return AccountInfo(
            status = userInfo.str("status") ?: "Active",
            expDateEpochSec = userInfo.longVal("exp_date"),
            activeConnections = userInfo.intVal("active_cons"),
            maxConnections = userInfo.intVal("max_connections"),
            isTrial = userInfo.str("is_trial") == "1"
        )
    }

    private suspend fun fetchCategoriesStreaming(provider: ProviderProfile, action: String): List<ProviderCategory> {
        val url = buildApiUrl(provider, action) ?: return emptyList()
        return runCatching {
            executeStream(url) { stream ->
                val result = ArrayList<ProviderCategory>()
                val seenIds = HashSet<String>()
                JsonReader(InputStreamReader(stream, Charsets.UTF_8)).use { reader ->
                    reader.isLenient = true
                    if (reader.peek() != JsonToken.BEGIN_ARRAY) return@executeStream emptyList()
                    reader.beginArray()
                    while (reader.hasNext()) {
                        if (reader.peek() != JsonToken.BEGIN_OBJECT) {
                            reader.skipValue()
                            continue
                        }
                        var id: String? = null
                        var name: String? = null
                        reader.beginObject()
                        while (reader.hasNext()) {
                            when (reader.nextName()) {
                                "category_id" -> id = reader.nextScalarAsString()
                                "category_name" -> name = reader.nextScalarAsString()
                                else -> reader.skipValue()
                            }
                        }
                        reader.endObject()
                        if (!id.isNullOrBlank() && seenIds.add(id)) {
                            result.add(ProviderCategory(id = id, name = name?.ifBlank { null } ?: "Category $id"))
                        }
                    }
                    reader.endArray()
                }
                result
            }
        }.getOrDefault(emptyList())
    }

    private suspend fun fetchStreamsStreaming(provider: ProviderProfile, action: String): List<StreamItem> {
        val url = buildApiUrl(provider, action) ?: return emptyList()
        return executeStream(url) { stream ->
            val result = ArrayList<StreamItem>(256)
            val seenIds = HashSet<String>(256)
            JsonReader(InputStreamReader(stream, Charsets.UTF_8)).use { reader ->
                reader.isLenient = true
                if (reader.peek() != JsonToken.BEGIN_ARRAY) {
                    throw IOException("Unexpected Xtream response for $action")
                }
                reader.beginArray()
                var dupCounter = 0
                while (reader.hasNext()) {
                    if (reader.peek() != JsonToken.BEGIN_OBJECT) {
                        reader.skipValue()
                        continue
                    }
                    val parsed = readStreamObject(reader)
                    if (parsed != null) {
                        val uniqueId = if (seenIds.add(parsed.id)) {
                            parsed.id
                        } else {
                            dupCounter += 1
                            "${parsed.id}#$dupCounter"
                        }
                        result.add(if (uniqueId == parsed.id) parsed else parsed.copy(id = uniqueId))
                    }
                }
                reader.endArray()
            }
            result
        }
    }

    private fun readStreamObject(reader: JsonReader): StreamItem? {
        var name: String? = null
        var title: String? = null
        var streamId: String? = null
        var fallbackId: String? = null
        var seriesId: String? = null
        var categoryId: String? = null
        var containerExt: String? = null
        var episodeNum: Int? = null
        var directSource: String? = null
        var streamIcon: String? = null
        var cover: String? = null
        var infoImage: String? = null
        var backdrop: String? = null
        var rating: Double? = null
        var rating5: Double? = null
        var addedTs: Long? = null
        var yearRaw: String? = null
        var genre: String? = null
        var epgId: String? = null
        var tvArchive = false
        var tvArchiveDays: Int? = null

        reader.beginObject()
        while (reader.hasNext()) {
            when (reader.nextName()) {
                "name" -> name = reader.nextScalarAsString()
                "title" -> title = reader.nextScalarAsString()
                "stream_id" -> streamId = reader.nextScalarAsString()
                "id" -> fallbackId = reader.nextScalarAsString()
                "series_id" -> seriesId = reader.nextScalarAsString()
                "category_id" -> categoryId = reader.nextScalarAsString()
                "container_extension" -> containerExt = reader.nextScalarAsString()
                "episode_num" -> episodeNum = reader.nextScalarAsString()?.toIntOrNull()
                "direct_source" -> {
                    val v = reader.nextScalarAsString()
                    if (v != null && v.startsWith("http", true)) directSource = v
                }
                "stream_icon" -> streamIcon = reader.nextScalarAsString()
                "cover" -> cover = reader.nextScalarAsString()
                "info" -> {
                    if (reader.peek() == JsonToken.BEGIN_OBJECT) {
                        reader.beginObject()
                        while (reader.hasNext()) {
                            when (reader.nextName()) {
                                "movie_image", "cover_big" -> {
                                    val candidate = reader.nextScalarAsString()
                                    if (infoImage == null && !candidate.isNullOrBlank()) infoImage = candidate
                                }
                                else -> reader.skipValue()
                            }
                        }
                        reader.endObject()
                    } else {
                        reader.skipValue()
                    }
                }
                "backdrop_path" -> backdrop = readFirstBackdrop(reader)
                "rating" -> rating = reader.nextScalarAsString()?.toDoubleOrNull()?.takeIf { it.isFinite() && it > 0.0 }
                "rating_5based" -> rating5 = reader.nextScalarAsString()?.toDoubleOrNull()?.takeIf { it.isFinite() && it > 0.0 }
                "added", "last_modified" -> {
                    val v = reader.nextScalarAsString()?.toLongOrNull()
                    if (addedTs == null && v != null) addedTs = v
                }
                "year", "releaseDate", "release_date" -> {
                    val v = reader.nextScalarAsString()
                    if (yearRaw == null && !v.isNullOrBlank()) yearRaw = v
                }
                "genre" -> genre = reader.nextScalarAsString()?.takeUnless { it.equals("n/a", true) }
                "epg_channel_id" -> epgId = reader.nextScalarAsString()
                "tv_archive" -> {
                    val v = reader.nextScalarAsString()
                    tvArchive = v == "1" || v.equals("true", true)
                }
                "tv_archive_duration" -> tvArchiveDays = reader.nextScalarAsString()?.toIntOrNull()?.takeIf { it > 0 }
                else -> reader.skipValue()
            }
        }
        reader.endObject()

        val finalName = name ?: title ?: "Untitled"
        val resolvedStreamId = streamId ?: fallbackId ?: seriesId
        val finalId = resolvedStreamId ?: finalName
        val artwork = XtreamUrlResolver.parseArtworkUrl(streamIcon)
            ?: XtreamUrlResolver.parseArtworkUrl(cover)
            ?: XtreamUrlResolver.parseArtworkUrl(infoImage)

        return StreamItem(
            id = finalId,
            name = finalName,
            streamId = resolvedStreamId,
            categoryId = categoryId,
            containerExtension = containerExt,
            episodeNumber = episodeNum,
            directSource = directSource,
            artwork = artwork,
            backdrop = backdrop,
            rating = rating ?: rating5?.times(2.0),
            addedTimestamp = addedTs,
            releaseYear = XtreamUrlResolver.parseYear(yearRaw),
            genreText = genre,
            epgChannelId = epgId,
            tvArchive = tvArchive,
            tvArchiveDays = tvArchiveDays
        )
    }

    private fun readFirstBackdrop(reader: JsonReader): String? {
        return when (reader.peek()) {
            JsonToken.BEGIN_ARRAY -> {
                var found: String? = null
                reader.beginArray()
                while (reader.hasNext()) {
                    val v = reader.nextScalarAsString()
                    if (found == null) {
                        found = XtreamUrlResolver.parseArtworkUrl(v, isBackdrop = true)
                    }
                }
                reader.endArray()
                found
            }
            JsonToken.STRING -> XtreamUrlResolver.parseArtworkUrl(reader.nextString(), isBackdrop = true)
            else -> {
                reader.skipValue()
                null
            }
        }
    }

    private fun JsonReader.nextScalarAsString(): String? = when (peek()) {
        JsonToken.STRING -> nextString().trim().takeIf { it.isNotEmpty() && !it.equals("null", true) }
        JsonToken.NUMBER -> nextString().trim().takeIf { it.isNotEmpty() }
        JsonToken.BOOLEAN -> nextBoolean().toString()
        JsonToken.NULL -> {
            nextNull()
            null
        }
        else -> {
            skipValue()
            null
        }
    }

    private fun parseStreamItem(obj: JsonObject, fallbackArtwork: String? = null): StreamItem? {
        val name = obj.str("name") ?: obj.str("title") ?: "Untitled"
        val streamId = obj.str("stream_id") ?: obj.str("id") ?: obj.str("series_id")
        val id = streamId ?: name
        val infoObj = obj["info"] as? JsonObject
        val artwork = listOf(
            obj.str("stream_icon"),
            obj.str("cover"),
            infoObj?.str("movie_image"),
            infoObj?.str("cover_big"),
            fallbackArtwork
        ).firstNotNullOfOrNull { XtreamUrlResolver.parseArtworkUrl(it, isBackdrop = false) }
        val backdrop = firstBackdrop(obj["backdrop_path"])
        val rating = obj.doubleVal("rating")?.takeIf { it > 0.0 }
            ?: obj.doubleVal("rating_5based")?.takeIf { it > 0.0 }?.times(2.0)
        val year = XtreamUrlResolver.parseYear(obj.str("year"))
            ?: XtreamUrlResolver.parseYear(obj.str("releaseDate"))
            ?: XtreamUrlResolver.parseYear(obj.str("release_date"))
        val genre = obj.str("genre")?.takeUnless { it.equals("n/a", true) }
        val archive = (obj.intVal("tv_archive") ?: 0) > 0

        return StreamItem(
            id = id,
            name = name,
            streamId = streamId,
            categoryId = obj.str("category_id"),
            containerExtension = obj.str("container_extension"),
            episodeNumber = obj.intVal("episode_num"),
            directSource = obj.str("direct_source")?.takeIf { it.startsWith("http", true) },
            artwork = artwork,
            backdrop = backdrop,
            rating = rating,
            addedTimestamp = obj.longVal("added") ?: obj.longVal("last_modified"),
            releaseYear = year,
            genreText = genre,
            epgChannelId = obj.str("epg_channel_id"),
            tvArchive = archive,
            tvArchiveDays = obj.intVal("tv_archive_duration")?.takeIf { it > 0 }
        )
    }

    private fun parseSeasons(
        episodesElement: JsonElement?,
        categoryId: String?,
        fallbackArtwork: String?
    ): List<SeasonBundle> {
        if (episodesElement == null) return emptyList()
        val bundles = mutableListOf<SeasonBundle>()
        when (episodesElement) {
            is JsonObject -> {
                for ((key, value) in episodesElement) {
                    val seasonNum = key.toIntOrNull() ?: 1
                    val arr = value as? JsonArray ?: continue
                    val eps = arr.mapIndexedNotNull { idx, el ->
                        val obj = el as? JsonObject ?: return@mapIndexedNotNull null
                        parseStreamItem(obj, fallbackArtwork)?.copy(
                            categoryId = categoryId,
                            episodeNumber = obj.intVal("episode_num") ?: (idx + 1)
                        )
                    }.sortedBy { it.episodeNumber ?: Int.MAX_VALUE }
                    if (eps.isNotEmpty()) {
                        bundles.add(SeasonBundle(seasonNumber = seasonNum, episodes = eps))
                    }
                }
            }
            is JsonArray -> {
                val eps = episodesElement.mapIndexedNotNull { idx, el ->
                    val obj = el as? JsonObject ?: return@mapIndexedNotNull null
                    parseStreamItem(obj, fallbackArtwork)?.copy(
                        categoryId = categoryId,
                        episodeNumber = obj.intVal("episode_num") ?: (idx + 1)
                    )
                }
                if (eps.isNotEmpty()) {
                    bundles.add(SeasonBundle(seasonNumber = 1, episodes = eps))
                }
            }
            else -> Unit
        }
        return bundles.sortedBy { it.seasonNumber }
    }

    private fun buildApiUrl(
        provider: ProviderProfile,
        action: String?,
        extra: Map<String, String> = emptyMap()
    ): String? {
        val base = XtreamUrlResolver.normalizeServer(provider.server)
        val parsed = "$base/player_api.php".toHttpUrlOrNull() ?: return null
        val builder = parsed.newBuilder()
            .addQueryParameter("username", provider.username.trim())
            .addQueryParameter("password", provider.password.trim())
        if (!action.isNullOrBlank()) {
            builder.addQueryParameter("action", action)
        }
        for ((k, v) in extra) {
            builder.addQueryParameter(k, v)
        }
        return builder.build().toString()
    }

    private suspend fun <T> executeStream(url: String, block: (InputStream) -> T): T {
        val req = Request.Builder()
            .url(url)
            .header("User-Agent", USER_AGENT)
            .get()
            .build()
        val call = httpClient.newCall(req)
        val completionHandle = currentCoroutineContext().job.invokeOnCompletion { cause ->
            if (cause != null) call.cancel()
        }
        try {
            call.execute().use { resp ->
                if (!resp.isSuccessful) {
                    throw IOException("HTTP ${resp.code}: ${resp.message}")
                }
                val body = resp.body ?: throw IOException("Empty response body")
                return body.byteStream().use(block)
            }
        } finally {
            completionHandle.dispose()
        }
    }

    /** The provider's guide link, unless the user or the playlist gave another. */
    fun guideUrl(provider: ProviderProfile, playlistGuideUrl: String?): String? =
        provider.guideUrl.trim().ifEmpty { null } ?: playlistGuideUrl ?: when (provider.sourceType) {
            ProviderSourceType.XTREAM -> buildApiUrl(provider, null)?.replace("/player_api.php?", "/xmltv.php?")
            else -> null
        }

    suspend fun fetchGuide(url: String, channels: List<StreamItem>, urlHash: String): TvGuide = withContext(Dispatchers.IO) {
        if (url.toHttpUrlOrNull() == null) throw IOException("Invalid guide link")
        executeStream(url) { stream -> XmltvParser.parse(stream, channels, System.currentTimeMillis() / 1_000L, urlHash) }
    }

    private suspend fun fetchText(url: String): String = executeStream(url) { stream ->
        stream.bufferedReader(Charsets.UTF_8).use { it.readText() }
    }

    private fun firstBackdrop(element: JsonElement?): String? = when (element) {
        is JsonArray -> element.firstNotNullOfOrNull {
            XtreamUrlResolver.parseArtworkUrl((it as? JsonPrimitive)?.contentOrNull, isBackdrop = true)
        }
        is JsonPrimitive -> XtreamUrlResolver.parseArtworkUrl(element.contentOrNull, isBackdrop = true)
        else -> null
    }

    private fun decodeMaybeBase64(raw: String): String {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return ""
        return runCatching {
            val decoded = Base64.decode(trimmed, Base64.DEFAULT)
            val text = String(decoded, Charsets.UTF_8)
            if (text.any { it.code < 9 || (it.code in 14..31) }) trimmed else text
        }.getOrDefault(trimmed)
    }

    private fun JsonObject.str(key: String): String? =
        (this[key] as? JsonPrimitive)?.contentOrNull?.trim()?.takeIf { it.isNotEmpty() && !it.equals("null", true) }

    private fun JsonObject.intVal(key: String): Int? =
        (this[key] as? JsonPrimitive)?.let { it.intOrNull ?: it.contentOrNull?.trim()?.toIntOrNull() }

    private fun JsonObject.longVal(key: String): Long? =
        (this[key] as? JsonPrimitive)?.let { it.longOrNull ?: it.contentOrNull?.trim()?.toLongOrNull() }

    private fun JsonObject.doubleVal(key: String): Double? =
        (this[key] as? JsonPrimitive)?.let { it.doubleOrNull ?: it.contentOrNull?.trim()?.toDoubleOrNull() }
}
