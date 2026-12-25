package com.ozotv.byd.data

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.Charset
import java.util.zip.GZIPInputStream

data class SubtitleResult(val id: String, val title: String, val language: String, val format: String, val url: String)

/** Finds subtitles on OpenSubtitles when a movie or episode has none in the wanted language. Only the title is sent. */
class SubtitleSearch(private val http: OkHttpClient, private val directory: File) {
    private val json = Json { ignoreUnknownKeys = true }

    suspend fun search(title: String, season: Int?, episode: Int?, languageCode: String): List<SubtitleResult> = withContext(Dispatchers.IO) {
        val url = "https://rest.opensubtitles.org/search/".toHttpUrl().newBuilder().apply {
            // The service requires its path parts in alphabetical order.
            episode?.let { addPathSegment("episode-$it") }
            addPathSegment("query-${title.lowercase()}")
            season?.let { addPathSegment("season-$it") }
            iso639(languageCode)?.let { addPathSegment("sublanguageid-$it") }
        }.build()
        parse(json, String(fetch(url.toString())))
    }

    /** Downloads [result] as UTF-8 text that the player can read. */
    suspend fun download(result: SubtitleResult, languageCode: String): String = withContext(Dispatchers.IO) {
        val raw = fetch(result.url)
        val bytes = if (raw.size > 2 && raw[0] == 0x1F.toByte() && raw[1] == 0x8B.toByte()) {
            GZIPInputStream(raw.inputStream()).use { input -> input.readNBytesCompat(MAX_BYTES) }
        } else raw
        decode(bytes, languageCode)
    }

    suspend fun save(text: String, format: String, delayMs: Long): File = withContext(Dispatchers.IO) {
        directory.mkdirs()
        directory.listFiles()?.forEach { it.delete() }
        File(directory, "subtitle-${System.nanoTime()}.$format").apply { writeText(if (delayMs == 0L) text else shifted(text, delayMs)) }
    }

    private fun fetch(url: String): ByteArray {
        val target = url.toHttpUrlOrNull()?.takeIf { it.isHttps || it.host.endsWith("opensubtitles.org") } ?: throw IOException("Bad link")
        http.newCall(Request.Builder().url(target).header("User-Agent", "OzOTVPlayer v1.1").build()).execute().use { response ->
            if (!response.isSuccessful) throw IOException("HTTP ${response.code}")
            return response.body?.byteStream()?.readNBytesCompat(MAX_BYTES) ?: throw IOException("Empty")
        }
    }

    private fun java.io.InputStream.readNBytesCompat(limit: Int): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        val buffer = ByteArray(16 * 1024)
        while (out.size() < limit) {
            val count = read(buffer)
            if (count < 0) break
            out.write(buffer, 0, count)
        }
        return out.toByteArray()
    }

    companion object {
        private const val MAX_BYTES = 5 * 1024 * 1024
        private val FORMATS = setOf("srt", "vtt", "ass", "ssa")
        private val srtTime = Regex("""(\d{1,2}):(\d{2}):(\d{2})([,.])(\d{3})""")
        private val assTime = Regex("""(\d):(\d{2}):(\d{2})\.(\d{2})""")

        fun iso639(code: String): String? = mapOf("en" to "eng", "ar" to "ara", "fr" to "fre", "es" to "spa", "de" to "ger", "tr" to "tur")[code]

        internal fun parse(json: Json, text: String): List<SubtitleResult> {
            val rows = runCatching { json.parseToJsonElement(text) as? JsonArray }.getOrNull() ?: return emptyList()
            return rows.mapNotNull { row ->
                fun value(key: String) = ((row as? JsonObject)?.get(key) as? JsonPrimitive)?.contentOrNull?.trim()?.ifEmpty { null }
                val url = value("SubDownloadLink") ?: return@mapNotNull null
                val format = value("SubFormat")?.lowercase() ?: "srt"
                if (format !in FORMATS) return@mapNotNull null
                SubtitleResult(value("IDSubtitleFile") ?: url, value("SubFileName") ?: "Subtitle", value("LanguageName").orEmpty(), format, url)
            }.take(20)
        }

        /** Many Arabic and Turkish files predate UTF-8. */
        internal fun decode(bytes: ByteArray, languageCode: String): String {
            val text = try {
                Charsets.UTF_8.newDecoder().decode(ByteBuffer.wrap(bytes)).toString()
            } catch (_: CharacterCodingException) {
                String(bytes, Charset.forName(when (languageCode) { "ar" -> "windows-1256"; "tr" -> "windows-1254"; else -> "windows-1252" }))
            }
            return text.removePrefix("\uFEFF")
        }

        /** Moves every line by [delayMs]; positive values show subtitles later. */
        internal fun shifted(text: String, delayMs: Long): String = if ("[Events]" in text) {
            assTime.replace(text) { match ->
                val (h, m, s, cs) = match.destructured
                val time = ((h.toLong() * 3_600 + m.toLong() * 60 + s.toLong()) * 1_000 + cs.toLong() * 10 + delayMs).coerceAtLeast(0)
                "%d:%02d:%02d.%02d".format(time / 3_600_000, time / 60_000 % 60, time / 1_000 % 60, time % 1_000 / 10)
            }
        } else {
            srtTime.replace(text) { match ->
                val (h, m, s, separator, ms) = match.destructured
                val time = ((h.toLong() * 3_600 + m.toLong() * 60 + s.toLong()) * 1_000 + ms.toLong() + delayMs).coerceAtLeast(0)
                "%02d:%02d:%02d%s%03d".format(time / 3_600_000, time / 60_000 % 60, time / 1_000 % 60, separator, time % 1_000)
            }
        }
    }
}
