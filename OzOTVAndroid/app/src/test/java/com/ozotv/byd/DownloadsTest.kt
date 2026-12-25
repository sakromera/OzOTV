package com.ozotv.byd

import com.ozotv.byd.data.DownloadStatus
import com.ozotv.byd.data.Downloads
import com.ozotv.byd.model.LibrarySection
import com.ozotv.byd.model.StreamItem
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import okhttp3.OkHttpClient
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.ServerSocket
import java.nio.file.Files
import java.util.Collections
import java.util.concurrent.Executors
import kotlin.concurrent.thread

class DownloadsTest {
    private val content = ByteArray(600_000) { (it * 31 % 251).toByte() }
    private val directory = Files.createTempDirectory("ozotv").toFile()
    private val dispatcher = Executors.newSingleThreadExecutor().asCoroutineDispatcher()
    private val scope = CoroutineScope(dispatcher)
    private val ranges: MutableList<String?> = Collections.synchronizedList(mutableListOf())
    private val server = ServerSocket(0)
    @Volatile private var cutAfter = Int.MAX_VALUE
    @Volatile private var type = "video/mp4"
    @Volatile private var status = 200
    @Volatile private var total: Int? = null

    init {
        thread(isDaemon = true) {
            while (!server.isClosed) {
                val socket = runCatching { server.accept() }.getOrNull() ?: break
                socket.use {
                    val lines = generateSequence { it.getInputStream().readHeaderLine() }.takeWhile(String::isNotEmpty).toList()
                    val range = lines.firstOrNull { line -> line.startsWith("Range:", true) }?.substringAfter("bytes=")?.trim()
                    ranges += range
                    val start = range?.removeSuffix("-")?.toInt() ?: 0
                    val code = if (status != 200) status else if (range != null) 206 else 200
                    val out = it.getOutputStream()
                    out.write(("HTTP/1.1 $code X\r\nContent-Type: $type\r\nContent-Length: ${content.size - start}\r\n" +
                        (if (code == 206) "Content-Range: bytes $start-${content.size - 1}/${total ?: content.size}\r\n" else "") + "Connection: close\r\n\r\n").toByteArray())
                    runCatching { out.write(content, start, minOf(cutAfter, content.size - start)); out.flush() }
                }
            }
        }
    }

    private fun java.io.InputStream.readHeaderLine(): String? {
        val line = StringBuilder()
        while (true) {
            val c = read()
            if (c < 0) return line.toString().ifEmpty { null }
            if (c == '\n'.code) return line.toString().trimEnd('\r')
            line.append(c.toChar())
        }
    }

    @After
    fun close() {
        server.close()
        scope.cancel()
        dispatcher.close()
        directory.deleteRecursively()
    }

    private fun downloads(url: String? = "http://127.0.0.1:${server.localPort}/movie.mp4") =
        Downloads(directory, OkHttpClient(), "test", scope) { url }.also { it.load() }

    private val movie = StreamItem(id = "7", name = "Movie", streamId = "7", containerExtension = "mp4")

    private fun Downloads.await(status: DownloadStatus) = runBlocking {
        withTimeout(10_000) { entries.first { all -> all.singleOrNull()?.status == status } }.single()
    }

    private fun Downloads.run(block: Downloads.() -> Unit) = runBlocking { withContext(dispatcher) { block() } }

    @Test
    fun continuesAPartialFileAfterTheAppRestarts() {
        cutAfter = 200_000
        val first = downloads()
        first.run { setAllowed(true); add("account", LibrarySection.MOVIES, movie, null, null) }
        val failed = first.await(DownloadStatus.FAILED)
        assertNull(first.localFile(failed))

        cutAfter = Int.MAX_VALUE
        val second = downloads()
        assertEquals(200_000L, second.entries.value.single().bytesWritten)
        second.run { setAllowed(true); resume(failed.id) }
        val done = second.await(DownloadStatus.DONE)
        assertEquals(listOf(null, "200000-"), ranges.toList())
        assertArrayEquals(content, second.localFile(done)!!.readBytes())
        assertNotNull(second.find("account", LibrarySection.MOVIES, "7"))
        assertNull(second.find("another", LibrarySection.MOVIES, "7"))
        assertFalse(directory.resolve("downloads.json").readText().contains("127.0.0.1"))

        second.run { delete(done.id) }
        assertEquals(listOf("downloads.json"), directory.list()!!.toList())
    }

    @Test
    fun neverJoinsTwoVersionsOfAFile() {
        cutAfter = 200_000
        val downloads = downloads()
        downloads.run { setAllowed(true); add("account", LibrarySection.MOVIES, movie, null, null) }
        val failed = downloads.await(DownloadStatus.FAILED)
        assertEquals(content.size.toLong(), failed.totalBytes)
        cutAfter = Int.MAX_VALUE
        total = 700_000
        downloads.run { resume(failed.id) }
        runBlocking { withTimeout(10_000) { downloads.entries.first { it.single().error?.contains("changed") == true } } }
        total = null
        downloads.run { resume(failed.id) }
        assertArrayEquals(content, downloads.localFile(downloads.await(DownloadStatus.DONE))!!.readBytes())
        assertEquals(listOf(null, "200000-", null), ranges.toList())
    }

    @Test
    fun keepsFilesWhenTheListCannotBeRead() {
        directory.resolve("movie.mp4").writeText("video")
        directory.resolve("downloads.json").writeText("{broken")
        assertTrue(downloads().entries.value.isEmpty())
        assertTrue(directory.resolve("movie.mp4").exists())
    }

    @Test
    fun continuesByItselfWhenTheConnectionReturns() {
        cutAfter = 200_000
        val downloads = downloads()
        downloads.run { setAllowed(true); add("account", LibrarySection.MOVIES, movie, null, null) }
        downloads.await(DownloadStatus.FAILED)
        cutAfter = Int.MAX_VALUE
        downloads.run { setAllowed(false); setAllowed(true) }
        assertArrayEquals(content, downloads.localFile(downloads.await(DownloadStatus.DONE))!!.readBytes())
    }

    @Test
    fun waitsUntilAllowed() {
        val downloads = downloads()
        downloads.run { add("account", LibrarySection.MOVIES, movie, null, null) }
        assertEquals(DownloadStatus.WAITING, downloads.entries.value.single().status)
        assertTrue(ranges.isEmpty())
        downloads.run { setAllowed(true) }
        downloads.await(DownloadStatus.DONE)
    }

    @Test
    fun rejectsErrorPagesAndPlaylists() {
        type = "text/html"
        val downloads = downloads()
        downloads.run { setAllowed(true); add("account", LibrarySection.MOVIES, movie, null, null) }
        assertEquals("This stream can't be downloaded.", downloads.await(DownloadStatus.FAILED).error)
        downloads.run { assertEquals(listOf("downloads.json"), directory.list()!!.toList()) }
        type = "video/mp4"
        status = 403
        downloads.run { resume(entries.value.single().id) }
        assertTrue(downloads.await(DownloadStatus.FAILED).error!!.contains("denied"))
    }
}
