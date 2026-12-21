package com.ozotv.byd.data

import com.ozotv.byd.model.ProviderProfile
import com.ozotv.byd.model.ProviderSourceType
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.net.Inet4Address
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.net.URLDecoder
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Lightweight local Wi-Fi HTTP pairing server so a phone on the same car hotspot / Wi-Fi
 * can scan the BYD screen's QR code and submit Xtream Codes or M3U credentials without typing
 * long URLs on the car touchscreen.
 */
class PhonePairingServer(
    private val onCredentialsReceived: (ProviderProfile) -> Unit
) {
    private val lock = Any()
    @Volatile private var serverSocket: ServerSocket? = null
    private var workerThread: Thread? = null
    private val clientPool = Executors.newFixedThreadPool(4) { r ->
        Thread(r, "OzOTV-BYD-PairClient").apply { isDaemon = true }
    }
    private val running = AtomicBoolean(false)
    private val stopped = AtomicBoolean(false)

    val isStopped: Boolean get() = stopped.get()

    val pairingUrl: String?
        get() {
            val port = serverSocket?.localPort ?: return null
            val ip = detectLocalIpv4Address() ?: return null
            return "http://$ip:$port"
        }

    /** Binds and starts accepting. Returns null if binding failed or [stop] was called (before or during startup). */
    fun start(): String? {
        if (stopped.get()) return null
        if (running.get()) return pairingUrl
        val socket = runCatching { ServerSocket(8787) }
            .recoverCatching { ServerSocket(0) }
            .getOrNull() ?: return null
        val worker = synchronized(lock) {
            if (stopped.get() || running.get()) {
                runCatching { socket.close() }
                return if (stopped.get()) null else pairingUrl
            }
            serverSocket = socket
            running.set(true)
            Thread({
                while (running.get() && !socket.isClosed) {
                    val client = runCatching { socket.accept() }.getOrNull() ?: break
                    if (!running.get()) {
                        runCatching { client.close() }
                        break
                    }
                    runCatching { clientPool.execute { handleClient(client) } }
                        .onFailure { runCatching { client.close() } }
                }
            }, "OzOTV-BYD-Pairing").apply { isDaemon = true }.also { workerThread = it }
        }
        worker.start()
        return if (stopped.get()) null else pairingUrl
    }

    /** Idempotent and thread-safe; closes the listening socket immediately, even mid-[start]. */
    fun stop() {
        if (!stopped.compareAndSet(false, true)) return
        val socket = synchronized(lock) {
            running.set(false)
            val current = serverSocket
            serverSocket = null
            workerThread = null
            current
        }
        runCatching { socket?.close() }
        runCatching { clientPool.shutdownNow() }
    }

    private fun handleClient(socket: Socket) {
        socket.use { client ->
            runCatching {
                client.soTimeout = 5000
                val input = client.getInputStream()
                val headerText = readHttpHeaders(input) ?: return
                val headerLines = headerText.split("\r\n")
                val requestLine = headerLines.firstOrNull() ?: return
                val parts = requestLine.split(" ")
                val method = parts.getOrNull(0)?.uppercase() ?: "GET"
                val path = parts.getOrNull(1) ?: "/"

                val contentLength = headerLines
                    .drop(1)
                    .firstOrNull { it.startsWith("Content-Length:", ignoreCase = true) }
                    ?.substringAfter(":")
                    ?.trim()
                    ?.toIntOrNull()
                    ?.coerceIn(0, 16_384)
                    ?: 0

                if (method == "POST" && path.startsWith("/pair")) {
                    val bodyBytes = readExactBytes(input, contentLength)
                    val body = String(bodyBytes, Charsets.UTF_8)
                    val profile = parseFormBody(body)
                    if (profile != null && profile.isValid && running.get()) {
                        onCredentialsReceived(profile)
                        sendHtml(client, 200, successHtml(escapeHtml(profile.name)))
                    } else {
                        sendHtml(client, 400, formHtml(error = "Please enter a valid Xtream server + login, or a valid M3U URL."))
                    }
                } else {
                    sendHtml(client, 200, formHtml())
                }
            }
        }
    }

    private fun readHttpHeaders(input: InputStream): String? {
        val out = ByteArrayOutputStream(512)
        var state = 0
        var total = 0
        while (total < 8192) {
            val b = input.read()
            if (b < 0) return null
            out.write(b)
            total += 1
            state = when (state) {
                0 -> if (b == '\r'.code) 1 else 0
                1 -> if (b == '\n'.code) 2 else if (b == '\r'.code) 1 else 0
                2 -> if (b == '\r'.code) 3 else 0
                3 -> if (b == '\n'.code) 4 else if (b == '\r'.code) 1 else 0
                else -> 0
            }
            if (state == 4) break
        }
        return out.toString(Charsets.UTF_8.name())
    }

    private fun readExactBytes(input: InputStream, count: Int): ByteArray {
        val buf = ByteArray(count)
        var offset = 0
        while (offset < count) {
            val n = input.read(buf, offset, count - offset)
            if (n <= 0) break
            offset += n
        }
        return if (offset == count) buf else buf.copyOf(offset)
    }

    private fun sendHtml(client: Socket, statusCode: Int, html: String) {
        val bytes = html.toByteArray(Charsets.UTF_8)
        val statusText = if (statusCode == 200) "OK" else "Bad Request"
        val headers = buildString {
            append("HTTP/1.1 $statusCode $statusText\r\n")
            append("Content-Type: text/html; charset=utf-8\r\n")
            append("Content-Length: ${bytes.size}\r\n")
            append("Connection: close\r\n\r\n")
        }
        client.getOutputStream().apply {
            write(headers.toByteArray(Charsets.UTF_8))
            write(bytes)
            flush()
        }
    }

    companion object {
        fun escapeHtml(raw: String): String = buildString(raw.length) {
            for (ch in raw) {
                when (ch) {
                    '&' -> append("&amp;")
                    '<' -> append("&lt;")
                    '>' -> append("&gt;")
                    '"' -> append("&quot;")
                    '\'' -> append("&#39;")
                    else -> append(ch)
                }
            }
        }

        fun parseFormBody(body: String): ProviderProfile? {
            val fields = body.split("&")
                .mapNotNull { pair ->
                    val idx = pair.indexOf('=')
                    if (idx <= 0) return@mapNotNull null
                    val key = URLDecoder.decode(pair.substring(0, idx), "UTF-8")
                    val value = URLDecoder.decode(pair.substring(idx + 1), "UTF-8")
                    key to if (key == "password") value else value.trim()
                }
                .toMap()

            val mode = fields["mode"]?.lowercase() ?: "xtream"
            val name = fields["name"]?.ifBlank { null }
            return if (mode == "m3u") {
                val url = fields["m3u_url"].orEmpty()
                if (url.isBlank()) return null
                ProviderProfile(
                    id = "provider-${UUID.randomUUID().toString().take(8)}",
                    name = name ?: "M3U Playlist",
                    sourceType = ProviderSourceType.M3U,
                    m3uUrl = url
                )
            } else {
                val server = XtreamUrlResolver.normalizeServer(fields["server"].orEmpty())
                val username = fields["username"].orEmpty()
                val password = fields["password"].orEmpty()
                if (server.isBlank() || username.isBlank() || password.isBlank()) return null
                ProviderProfile(
                    id = "provider-${UUID.randomUUID().toString().take(8)}",
                    name = name ?: server.removePrefix("https://").removePrefix("http://").substringBefore("/"),
                    sourceType = ProviderSourceType.XTREAM,
                    server = server,
                    username = username,
                    password = password
                )
            }
        }

        fun detectLocalIpv4Address(): String? {
            val interfaces = runCatching { NetworkInterface.getNetworkInterfaces().toList() }.getOrNull() ?: return null
            val candidates = interfaces
                .asSequence()
                .filter { it.isUp && !it.isLoopback && !it.isVirtual }
                .flatMap { iface ->
                    val ifaceName = iface.name.lowercase()
                    iface.inetAddresses.toList().asSequence()
                        .filterIsInstance<Inet4Address>()
                        .mapNotNull { addr -> addr.hostAddress?.takeIf { !it.startsWith("127.") } }
                        .map { ip -> ifaceName to ip }
                }
                .toList()

            return candidates.minByOrNull { (iface, ip) ->
                val isWifiOrAp = iface.startsWith("wlan") || iface.startsWith("ap") ||
                    iface.startsWith("swlan") || iface.startsWith("en")
                val isCellular = iface.startsWith("rmnet") || iface.startsWith("ccmni") || iface.startsWith("pdp")
                val isLanIp = ip.startsWith("192.168.") || ip.startsWith("10.") ||
                    (ip.startsWith("172.") && ip.split(".").getOrNull(1)?.toIntOrNull() in 16..31)
                when {
                    isWifiOrAp && isLanIp -> 0
                    isLanIp && !isCellular -> 1
                    isWifiOrAp -> 2
                    !isCellular -> 3
                    else -> 4
                }
            }?.second
        }

        private fun formHtml(error: String? = null): String = """
            <!DOCTYPE html>
            <html lang="en">
            <head>
              <meta charset="utf-8" />
              <meta name="viewport" content="width=device-width,initial-scale=1" />
              <title>OzOTV · Quick Setup</title>
              <style>
                body { font-family: -apple-system, system-ui, sans-serif; background: #080B12; color: #F1F5F9; margin: 0; padding: 24px; }
                .card { max-width: 460px; margin: 0 auto; background: #111827; border: 1px solid #1E293B; border-radius: 18px; padding: 24px; }
                h1 { font-size: 22px; margin: 0 0 6px; color: #22D3EE; }
                p { color: #94A3B8; font-size: 14px; margin: 0 0 18px; }
                label { display: block; font-size: 13px; color: #CBD5E1; margin: 12px 0 6px; }
                input, select { width: 100%; box-sizing: border-box; padding: 12px; border-radius: 10px; border: 1px solid #334155; background: #0B1220; color: #F8FAFC; font-size: 15px; }
                button { width: 100%; margin-top: 20px; padding: 14px; border: 0; border-radius: 12px; background: #06B6D4; color: #041219; font-weight: 700; font-size: 16px; cursor: pointer; }
                .err { background: #7F1D1D; color: #FECACA; padding: 10px 12px; border-radius: 10px; margin-bottom: 12px; font-size: 13px; }
              </style>
              <script>
                function toggleMode(v) {
                  document.getElementById('xtream-fields').style.display = v === 'xtream' ? 'block' : 'none';
                  document.getElementById('m3u-fields').style.display = v === 'm3u' ? 'block' : 'none';
                }
              </script>
            </head>
            <body>
              <div class="card">
                <h1>OzOTV Quick Setup</h1>
                <p>Send your Xtream Codes or M3U playlist directly to OzOTV over local Wi-Fi.</p>
                ${if (error != null) "<div class=\"err\">$error</div>" else ""}
                <form method="POST" action="/pair">
                  <label>Provider Type</label>
                  <select name="mode" onchange="toggleMode(this.value)">
                    <option value="xtream">Xtream Codes</option>
                    <option value="m3u">M3U / M3U8 Playlist URL</option>
                  </select>
                  <label>Display Name (optional)</label>
                  <input name="name" placeholder="My IPTV Provider" />
                  <div id="xtream-fields">
                    <label>Server URL</label>
                    <input name="server" placeholder="http://provider.example:8080" />
                    <label>Username</label>
                    <input name="username" autocomplete="username" />
                    <label>Password</label>
                    <input name="password" type="password" autocomplete="current-password" />
                  </div>
                  <div id="m3u-fields" style="display:none">
                    <label>M3U / M3U8 URL</label>
                    <input name="m3u_url" placeholder="https://example.com/playlist.m3u8" />
                  </div>
                  <button type="submit">Send to OzOTV</button>
                </form>
              </div>
            </body>
            </html>
        """.trimIndent()

        private fun successHtml(name: String): String = """
            <!DOCTYPE html>
            <html lang="en">
            <head>
              <meta charset="utf-8" />
              <meta name="viewport" content="width=device-width,initial-scale=1" />
              <title>Sent to OzOTV</title>
              <style>
                body { font-family: -apple-system, system-ui, sans-serif; background: #080B12; color: #F1F5F9; display:flex; align-items:center; justify-content:center; min-height:100vh; margin:0; padding:24px; }
                .card { max-width: 420px; text-align:center; background:#111827; border:1px solid #0E7490; border-radius:18px; padding:28px; }
                h1 { color: #22D3EE; margin: 0 0 8px; }
                p { color: #94A3B8; }
              </style>
            </head>
            <body>
              <div class="card">
                <h1>Sent to OzOTV!</h1>
                <p><strong>$name</strong> has been received. Review and save the provider in OzOTV.</p>
              </div>
            </body>
            </html>
        """.trimIndent()
    }
}
