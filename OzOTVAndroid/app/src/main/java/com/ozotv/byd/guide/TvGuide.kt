package com.ozotv.byd.guide

import com.ozotv.byd.discover.Titles
import com.ozotv.byd.model.EpgProgram
import com.ozotv.byd.model.ProviderProfile
import com.ozotv.byd.model.ProviderSourceType
import com.ozotv.byd.model.StreamItem
import com.ozotv.byd.data.XtreamUrlResolver
import kotlinx.serialization.Serializable
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import org.xml.sax.Attributes
import org.xml.sax.InputSource
import org.xml.sax.SAXException
import org.xml.sax.helpers.DefaultHandler
import java.io.InputStream
import java.io.PushbackInputStream
import java.io.StringReader
import java.time.Instant
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.util.zip.GZIPInputStream
import javax.xml.parsers.SAXParserFactory

/** Programmes for the provider's channels, by lowercase XMLTV channel ID. */
@Serializable
data class TvGuide(
    val fetchedAtMs: Long,
    val sourceUrlHash: String = "",
    val programs: Map<String, List<EpgProgram>> = emptyMap(),
    val idsByName: Map<String, String> = emptyMap()
) {
    fun forChannel(channel: StreamItem): List<EpgProgram> =
        channel.epgChannelId?.trim()?.lowercase()?.let(programs::get)
            ?: idsByName[nameKey(channel.name)]?.let(programs::get)
            ?: emptyList()

    companion object {
        /** Compares "UK| Sky News FHD" with "Sky News" from a guide. */
        fun nameKey(name: String): String = Titles.key(name).filter(Char::isLetterOrDigit)
    }
}

data class GuideState(val guide: TvGuide? = null, val isLoading: Boolean = false, val error: String? = null)

object XmltvParser {
    private const val MAX_PROGRAMS = 120_000
    private const val HOUR = 3_600L

    /**
     * Reads XMLTV, gzipped or not, keeping only what the grid can show for [channels]. Guides often list thousands of
     * channels the provider doesn't have, which would not fit in memory.
     */
    fun parse(input: InputStream, channels: List<StreamItem>, nowSec: Long, urlHash: String = ""): TvGuide {
        val stream = PushbackInputStream(input.buffered(), 2)
        val first = stream.read()
        val second = stream.read()
        if (second >= 0) stream.unread(second)
        if (first >= 0) stream.unread(first)
        val source = if (first == 0x1F && second == 0x8B) GZIPInputStream(stream) else stream

        val archived = channels.filter { it.tvArchive }.mapNotNullTo(HashSet()) { it.epgChannelId?.trim()?.lowercase() }
        val wantedIds = channels.mapNotNullTo(HashSet()) { it.epgChannelId?.trim()?.lowercase()?.ifEmpty { null } }
        val wantedNames = channels.mapTo(HashSet()) { TvGuide.nameKey(it.name) }.apply { remove("") }
        val programs = HashMap<String, MutableList<EpgProgram>>()
        val idsByName = HashMap<String, String>()
        val matchedByName = HashSet<String>()
        var count = 0

        val handler = object : DefaultHandler() {
            private val text = StringBuilder()
            private var isCapturing = false
            private var channelId = ""
            private var start = 0L
            private var end = 0L
            private var title: String? = null
            private var description: String? = null
            private var isWanted = false

            override fun startElement(uri: String?, localName: String?, qName: String, attributes: Attributes) {
                when (qName) {
                    "channel" -> channelId = attributes.getValue("id")?.trim()?.lowercase().orEmpty()
                    "display-name" -> capture()
                    "programme" -> {
                        channelId = attributes.getValue("channel")?.trim()?.lowercase().orEmpty()
                        title = null
                        description = null
                        isWanted = channelId in wantedIds || channelId in matchedByName
                        if (!isWanted) return
                        start = time(attributes.getValue("start")) ?: 0L
                        end = time(attributes.getValue("stop")) ?: 0L
                        val earliest = nowSec - if (channelId in archived) 48 * HOUR else 6 * HOUR
                        isWanted = start > 0 && end > start && end > earliest && start < nowSec + 36 * HOUR
                    }
                    "title" -> if (isWanted && title == null) capture()
                    "desc" -> if (isWanted && description == null) capture()
                }
            }

            private fun capture() {
                text.setLength(0)
                isCapturing = true
            }

            override fun characters(ch: CharArray, offset: Int, length: Int) {
                if (isCapturing && text.length < 400) text.appendRange(ch, offset, offset + length)
            }

            override fun endElement(uri: String?, localName: String?, qName: String) {
                when (qName) {
                    "display-name" -> {
                        val key = TvGuide.nameKey(text.toString())
                        if (channelId.isNotEmpty() && key in wantedNames && key !in idsByName) {
                            idsByName[key] = channelId
                            matchedByName += channelId
                        }
                    }
                    "title" -> if (isCapturing) title = text.trim().toString()
                    "desc" -> if (isCapturing) description = text.trim().take(300).toString().ifEmpty { null }
                    "programme" -> {
                        val name = title
                        if (isWanted && !name.isNullOrEmpty()) {
                            programs.getOrPut(channelId) { ArrayList() } += EpgProgram("$channelId-$start", name, description, start, end)
                            if (++count >= MAX_PROGRAMS) throw LimitReached()
                        }
                        isWanted = false
                    }
                }
                isCapturing = false
            }

            // Never fetch a DTD or any other file the guide points at.
            override fun resolveEntity(publicId: String?, systemId: String?) = InputSource(StringReader(""))
        }
        try {
            SAXParserFactory.newInstance().newSAXParser().parse(InputSource(source), handler)
        } catch (_: LimitReached) {
            // Keep what fits.
        } catch (error: SAXException) {
            // Many guides end abruptly or contain a stray character; what was read before that is still right.
            if (programs.isEmpty()) throw java.io.IOException("Unreadable guide", error)
        }
        return TvGuide(nowSec * 1_000L, urlHash, programs.mapValues { (_, all) -> all.sortedBy { it.startEpochSec }.distinctBy { it.startEpochSec } }, idsByName)
    }

    private class LimitReached : SAXException()

    /** "20251225180000 +0200"; without an offset the time is UTC. */
    internal fun time(raw: String?): Long? {
        val text = raw?.trim() ?: return null
        val digits = text.takeWhile(Char::isDigit)
        if (digits.length < 12) return null
        fun part(from: Int, to: Int) = digits.substring(from, to).toInt()
        val offset = text.drop(digits.length).trim()
        val seconds = if (offset.length == 5 && offset[0] in "+-" && offset.drop(1).all(Char::isDigit)) {
            (offset.substring(1, 3).toInt() * 3600 + offset.substring(3, 5).toInt() * 60) * if (offset[0] == '-') -1 else 1
        } else 0
        return runCatching {
            java.time.LocalDateTime.of(part(0, 4), part(4, 6), part(6, 8), part(8, 10), part(10, 12), if (digits.length >= 14) part(12, 14) else 0)
                .toEpochSecond(ZoneOffset.ofTotalSeconds(seconds))
        }.getOrNull()
    }
}

object CatchUp {
    fun isAvailable(program: EpgProgram, channel: StreamItem, nowSec: Long): Boolean {
        if (!channel.tvArchive || program.startEpochSec >= nowSec) return false
        return program.endEpochSec >= nowSec - (channel.tvArchiveDays ?: 3).coerceAtLeast(1) * 86_400L
    }

    fun url(channel: StreamItem, program: EpgProgram, provider: ProviderProfile): String? {
        val start = program.startEpochSec
        val end = program.endEpochSec
        val seconds = (end - start).coerceAtLeast(60)
        channel.catchupSource?.takeIf { it.isNotBlank() }?.let { template ->
            val filled = listOf(
                "\${start}" to start, "\${timestamp}" to start, "\${end}" to end, "\${duration}" to seconds,
                "{utc}" to start, "{utcend}" to end, "{duration}" to seconds
            ).fold(template) { text, (key, value) -> text.replace(key, "$value") }
            if (filled.toHttpUrlOrNull() != null) return filled
            val base = channel.directSource ?: return null
            return base + (if ('?' in base) "&" else "?") + filled.trimStart('?', '&')
        }
        if (provider.sourceType != ProviderSourceType.XTREAM) return null
        val id = channel.streamId?.ifBlank { null } ?: return null
        val token = DateTimeFormatter.ofPattern("yyyy-MM-dd:HH-mm").withZone(ZoneOffset.UTC).format(Instant.ofEpochSecond(start))
        return XtreamUrlResolver.normalizeServer(provider.server).toHttpUrlOrNull()?.newBuilder()
            ?.addPathSegment("timeshift")?.addPathSegment(provider.username.trim())?.addPathSegment(provider.password.trim())
            ?.addPathSegment("${(seconds + 59) / 60}")?.addPathSegment(token)?.addPathSegment("$id.ts")?.build()?.toString()
    }
}
