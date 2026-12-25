package com.ozotv.byd.sync

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.util.Log
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import java.io.DataInputStream
import java.io.IOException
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import kotlin.coroutines.resume

/**
 * Finds iPhones and Apple TVs with OzOTV open on the same Wi-Fi and exchanges data with them. One exchange updates both
 * sides, so this device never needs to accept connections.
 */
class NearbySync(context: Context) {
    data class Peer(val name: String, val address: InetAddress, val port: Int)

    private val nsd = context.applicationContext.getSystemService(Context.NSD_SERVICE) as? NsdManager

    suspend fun findPeers(): List<Peer> {
        val manager = nsd ?: return emptyList()
        val found = Channel<NsdServiceInfo>(Channel.UNLIMITED)
        val listener = object : NsdManager.DiscoveryListener {
            override fun onServiceFound(info: NsdServiceInfo) { found.trySend(info) }
            override fun onServiceLost(info: NsdServiceInfo) = Unit
            override fun onDiscoveryStarted(type: String) = Unit
            override fun onDiscoveryStopped(type: String) { found.close() }
            override fun onStartDiscoveryFailed(type: String, code: Int) { found.close() }
            override fun onStopDiscoveryFailed(type: String, code: Int) = Unit
        }
        val services = LinkedHashMap<String, NsdServiceInfo>()
        try {
            manager.discoverServices(SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, listener)
            withTimeoutOrNull(DISCOVERY_MS) { for (info in found) services[info.serviceName] = info }
        } catch (error: RuntimeException) {
            if (error is kotlinx.coroutines.CancellationException) throw error
            Log.w("OzOTVSync", "Could not look for nearby devices: ${error.javaClass.simpleName}")
        } finally {
            runCatching { manager.stopServiceDiscovery(listener) }
        }
        // Android only resolves one service at a time.
        return services.values.take(MAX_PEERS).mapNotNull { info -> withTimeoutOrNull(RESOLVE_MS) { resolve(manager, info) } }
    }

    @Suppress("DEPRECATION")
    private suspend fun resolve(manager: NsdManager, info: NsdServiceInfo): Peer? = suspendCancellableCoroutine { result ->
        manager.resolveService(info, object : NsdManager.ResolveListener {
            override fun onResolveFailed(failed: NsdServiceInfo, code: Int) { if (result.isActive) result.resume(null) }
            override fun onServiceResolved(resolved: NsdServiceInfo) {
                val address = resolved.host
                if (result.isActive) result.resume(address?.let { Peer(resolved.serviceName, it, resolved.port) })
            }
        })
    }

    /** Sends [bundle] and returns the other device's merged copy, or null if it didn't answer or has another sign-in. */
    suspend fun exchange(peer: Peer, bundle: JsonObject, secret: ByteArray): JsonObject? = withContext(Dispatchers.IO) {
        val sealed = SyncSeal.seal(bundle, secret) ?: return@withContext null
        val frame = SyncFrame.encode(JsonObject(mapOf("kind" to JsonPrimitive(KIND), "sealedSync" to JsonPrimitive(sealed)))) ?: return@withContext null
        try {
            Socket().use { socket ->
                socket.connect(InetSocketAddress(peer.address, peer.port), CONNECT_MS)
                socket.soTimeout = READ_MS
                socket.getOutputStream().apply { write(frame); flush() }
                val input = DataInputStream(socket.getInputStream())
                val header = ByteArray(SyncFrame.HEADER_BYTES).also(input::readFully)
                val length = SyncFrame.bodyLength(header) ?: return@withContext null
                val reply = SyncFrame.decodeBody(ByteArray(length).also(input::readFully)) ?: return@withContext null
                (reply["sealedSync"] as? JsonPrimitive)?.contentOrNull?.let { SyncSeal.open(it, secret) }
            }
        } catch (error: IOException) {
            Log.w("OzOTVSync", "${peer.name} did not answer: ${error.javaClass.simpleName}")
            null
        }
    }

    private companion object {
        const val SERVICE_TYPE = "_ozotv-remote._tcp"
        const val KIND = "syncExchange"
        const val DISCOVERY_MS = 4_000L
        const val RESOLVE_MS = 3_000L
        const val CONNECT_MS = 4_000
        const val READ_MS = 8_000
        const val MAX_PEERS = 8
    }
}
