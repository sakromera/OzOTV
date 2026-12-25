package com.ozotv.byd.data

import android.util.Log
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.StreamItem
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.flow.updateAndGet
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import okhttp3.Call
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.security.MessageDigest
import kotlin.coroutines.coroutineContext

@Serializable
enum class DownloadStatus { WAITING, DOWNLOADING, PAUSED, FAILED, DONE }

@Serializable
data class DownloadEntry(
    val id: String,
    val accountKey: String,
    val section: LibrarySection,
    val item: StreamItem,
    val series: StreamItem? = null,
    val seasonNumber: Int? = null,
    val fileName: String,
    val status: DownloadStatus = DownloadStatus.WAITING,
    val bytesWritten: Long = 0L,
    val totalBytes: Long = 0L,
    /** The provider's ETag or modification date, so a resumed download never mixes two versions of a file. */
    val validator: String? = null,
    /** English key for translation. */
    val error: String? = null
) {
    val progress: Float get() = if (totalBytes > 0L) (bytesWritten.toFloat() / totalBytes).coerceIn(0f, 1f) else 0f
}

/**
 * Saves movies and episodes for watching without a connection, one at a time. A partial file is kept, so a download
 * continues where it stopped after a pause, a lost connection or the car being switched off. Links hold the provider's
 * password, so they are looked up when needed and never saved.
 *
 * Everything except [load] must be called on [scope]'s thread, which must queue new coroutines (not `Main.immediate`).
 */
class Downloads(
    private val directory: File,
    private val http: OkHttpClient,
    private val userAgent: String,
    private val scope: CoroutineScope,
    /** Checked right before each download, in case the network just changed. */
    private val canStart: () -> Boolean = { true },
    private val urlFor: (DownloadEntry) -> String?
) {
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private val manifest = File(directory, "downloads.json")
    private val _entries = MutableStateFlow<List<DownloadEntry>>(emptyList())
    val entries: StateFlow<List<DownloadEntry>> = _entries.asStateFlow()

    private var job: Job? = null
    @Volatile private var call: Call? = null
    private var runningId: String? = null
    private var isAllowed = false

    /** Reads saved downloads. Call from a background thread before anything else. */
    fun load() {
        directory.mkdirs()
        val saved = try {
            if (manifest.exists()) json.decodeFromString<List<DownloadEntry>>(manifest.readText()) else emptyList()
        } catch (error: IOException) {
            // Without the list, there's no telling which files belong to the user, so none are deleted.
            return Unit.also { Log.w("OzOTVDownloads", "Could not read the download list") }
        } catch (error: SerializationException) {
            return Unit.also { Log.w("OzOTVDownloads", "The download list is damaged") }
        }
        _entries.value = saved.mapNotNull { entry ->
            when {
                entry.status == DownloadStatus.DONE -> entry.takeIf { file(it).exists() }
                entry.status == DownloadStatus.DOWNLOADING -> entry.copy(status = DownloadStatus.WAITING, bytesWritten = partial(entry).length())
                else -> entry.copy(bytesWritten = partial(entry).length())
            }
        }
        val known = _entries.value.flatMapTo(HashSet()) { listOf(it.fileName, "${it.fileName}.part") }
        directory.listFiles()?.filter { it.name !in known && it != manifest }?.forEach { it.delete() }
    }

    fun find(accountKey: String, section: LibrarySection, itemId: String): DownloadEntry? =
        _entries.value.firstOrNull { it.id == idFor(accountKey, section, itemId) }

    fun localFile(entry: DownloadEntry): File? = file(entry).takeIf { entry.status == DownloadStatus.DONE && it.exists() }

    fun add(accountKey: String, section: LibrarySection, item: StreamItem, series: StreamItem?, seasonNumber: Int?) {
        val id = idFor(accountKey, section, item.id)
        if (_entries.value.any { it.id == id }) return resume(id)
        val extension = item.containerExtension?.lowercase()?.takeIf { it.length in 2..4 && it.all(Char::isLetterOrDigit) } ?: "mp4"
        edit { it + DownloadEntry(id, accountKey, section, item, series, seasonNumber, "${hash(id)}.$extension") }
        startNext()
    }

    fun pause(id: String) {
        update(id) { if (it.status == DownloadStatus.DONE) it else it.copy(status = DownloadStatus.PAUSED) }
        if (runningId == id) stopRunning()
        startNext()
    }

    fun resume(id: String) {
        update(id) { if (it.status == DownloadStatus.PAUSED || it.status == DownloadStatus.FAILED) it.copy(status = DownloadStatus.WAITING, error = null) else it }
        startNext()
    }

    fun delete(id: String) {
        val entry = _entries.value.firstOrNull { it.id == id } ?: return
        if (runningId == id) stopRunning()
        edit { all -> all.filterNot { it.id == id } }
        file(entry).delete()
        partial(entry).delete()
        startNext()
    }

    /** Downloads wait while [allowed] is false, for example on mobile data or while something is streaming. */
    fun setAllowed(allowed: Boolean) {
        if (isAllowed == allowed) return
        isAllowed = allowed
        if (allowed) retryLostConnections() else {
            runningId?.let { id -> update(id) { it.copy(status = DownloadStatus.WAITING) } }
            stopRunning()
        }
    }

    /** Downloads that stopped because the connection dropped pick up again by themselves. */
    fun retryLostConnections() {
        edit { all -> all.map { if (it.status == DownloadStatus.FAILED && it.error == CONNECTION_LOST) it.copy(status = DownloadStatus.WAITING, error = null) else it } }
        startNext()
    }

    private fun stopRunning() {
        // The job is kept so the next download can wait for its file to be closed.
        job?.cancel()
        call?.cancel()
        runningId = null
    }

    private fun startNext() {
        if (!isAllowed || runningId != null) return
        val next = _entries.value.firstOrNull { it.status == DownloadStatus.WAITING } ?: return
        if (!canStart()) return
        val previous = job
        runningId = next.id
        update(next.id) { it.copy(status = DownloadStatus.DOWNLOADING) }
        job = scope.launch {
            // The cancelled download may still be writing to the same file.
            previous?.join()
            val result = try {
                withContext(Dispatchers.IO) { fetch(next) }
                null
            } catch (error: CancellationException) {
                throw error
            } catch (error: DownloadProblem) {
                error.key
            } catch (error: IOException) {
                Log.w("OzOTVDownloads", "Download stopped: ${error.javaClass.simpleName}")
                CONNECTION_LOST
            }
            if (runningId != next.id) return@launch
            runningId = null
            job = null
            update(next.id) {
                if (result == null) it.copy(status = DownloadStatus.DONE, bytesWritten = file(it).length(), totalBytes = file(it).length(), error = null)
                else it.copy(status = DownloadStatus.FAILED, error = result)
            }
            startNext()
        }
    }

    private class DownloadProblem(val key: String) : IOException(key)

    private suspend fun fetch(entry: DownloadEntry) {
        val url = urlFor(entry)?.toHttpUrlOrNull() ?: throw DownloadProblem(/* l10n */ "This title is no longer available from the provider.")
        if (url.encodedPath.endsWith(".m3u8", ignoreCase = true)) throw DownloadProblem(/* l10n */ "This stream can't be downloaded.")
        val part = partial(entry)
        val have = part.length()
        val request = Request.Builder().url(url).header("User-Agent", userAgent)
            .apply {
                if (have > 0L) {
                    header("Range", "bytes=$have-")
                    entry.validator?.let { header("If-Range", it) }
                }
            }.build()
        coroutineContext.ensureActive()
        val current = http.newCall(request).also { call = it }
        try {
            current.execute().use { response ->
                if (response.code == 416 && have > 0L) {
                    val total = response.header("Content-Range")?.substringAfterLast('/')?.toLongOrNull()
                    if (total == have && (entry.totalBytes == 0L || entry.totalBytes == total)) return finish(entry)
                    part.delete()
                    throw DownloadProblem(/* l10n */ "The file changed on the provider. Try again.")
                }
                if (!response.isSuccessful) throw DownloadProblem(PlaybackSourcePolicy.failure(response.code, invalidFormat = false).message)
                val body = response.body ?: throw DownloadProblem(/* l10n */ "The provider could not load this stream.")
                val type = body.contentType()
                if (type?.type == "text" || type?.subtype?.contains("mpegurl", ignoreCase = true) == true || type?.subtype == "json") {
                    throw DownloadProblem(/* l10n */ "This stream can't be downloaded.")
                }
                val range = response.header("Content-Range").orEmpty()
                val rangeTotal = range.substringAfterLast('/', "").toLongOrNull() ?: 0L
                val resumes = response.code == 206 && range.startsWith("bytes $have-") &&
                    (rangeTotal == 0L || entry.totalBytes == 0L || rangeTotal == entry.totalBytes)
                if (response.code == 206 && !resumes) {
                    part.delete()
                    throw DownloadProblem(/* l10n */ "The file changed on the provider. Try again.")
                }
                // The old part must be gone before the new version's details are saved, or a later attempt would join the two.
                if (!resumes) part.delete()
                val start = if (resumes) have else 0L
                val length = body.contentLength()
                val total = if (length > 0L) start + length else 0L
                val validator = response.header("ETag")?.takeUnless { it.startsWith("W/") } ?: response.header("Last-Modified")
                withContext(scope.coroutineContext.minusKey(Job)) {
                    update(entry.id) { it.copy(totalBytes = total, validator = validator ?: it.validator.takeIf { resumes }) }
                }
                if (length > 0L && directory.usableSpace < length + FREE_SPACE_MARGIN) throw DownloadProblem(/* l10n */ "There isn't enough free space.")
                var written = start
                var reportedAt = 0L
                FileOutputStream(part, resumes).use { out ->
                    val input = body.byteStream()
                    val buffer = ByteArray(128 * 1024)
                    while (true) {
                        coroutineContext.ensureActive()
                        val count = input.read(buffer)
                        if (count < 0) break
                        out.write(buffer, 0, count)
                        written += count
                        val now = System.nanoTime() / 1_000_000L
                        if (now - reportedAt > 700L) {
                            reportedAt = now
                            // Progress is not saved: the partial file's size is the truth.
                            _entries.update { all -> all.map { if (it.id == entry.id) it.copy(bytesWritten = written, totalBytes = total) else it } }
                        }
                    }
                }
                if (total > 0L && written != total) throw IOException("Incomplete")
                finish(entry)
            }
        } catch (error: IOException) {
            coroutineContext.ensureActive()
            throw error
        } finally {
            call = null
        }
    }

    private fun finish(entry: DownloadEntry) {
        if (!partial(entry).renameTo(file(entry))) throw IOException("Could not finish the file")
    }

    private fun file(entry: DownloadEntry) = File(directory, entry.fileName)
    private fun partial(entry: DownloadEntry) = File(directory, "${entry.fileName}.part")

    private fun update(id: String, change: (DownloadEntry) -> DownloadEntry) = edit { all -> all.map { if (it.id == id) change(it) else it } }

    private fun edit(change: (List<DownloadEntry>) -> List<DownloadEntry>) {
        val updated = _entries.updateAndGet(change)
        val temp = File(directory, "downloads.json.tmp")
        runCatching {
            temp.writeText(json.encodeToString(updated))
            temp.renameTo(manifest)
        }.onFailure { Log.w("OzOTVDownloads", "Could not save the download list") }
    }

    companion object {
        private const val CONNECTION_LOST = /* l10n */ "The connection was lost. Try again to continue."
        private const val FREE_SPACE_MARGIN = 300L * 1024 * 1024

        fun idFor(accountKey: String, section: LibrarySection, itemId: String) = "${hash(accountKey).take(12)}-${section.name}-$itemId"

        private fun hash(text: String): String =
            MessageDigest.getInstance("SHA-256").digest(text.toByteArray()).take(12).joinToString("") { "%02x".format(it) }
    }
}
