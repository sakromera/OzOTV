package com.ozotv.byd.data

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonObject
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/** The user's own Trakt application and token. Nothing is sent until both are filled in and it is turned on. */
@Serializable
data class TraktConfig(val enabled: Boolean = false, val clientId: String = "", val accessToken: String = "") {
    val isReady: Boolean get() = enabled && clientId.isNotBlank() && accessToken.isNotBlank()
}

object Trakt {
    enum class Action { START, PAUSE, STOP }

    fun request(
        config: TraktConfig, action: Action, title: String, year: Int?, season: Int?, episode: Int?, progressPercent: Double
    ): Request? {
        if (!config.isReady || title.isBlank()) return null
        val body = buildJsonObject {
            put("progress", progressPercent.coerceIn(0.0, 100.0))
            putJsonObject(if (episode != null) "show" else "movie") {
                put("title", title)
                year?.let { put("year", it) }
            }
            if (episode != null) putJsonObject("episode") {
                put("season", season ?: 1)
                put("number", episode)
            }
        }
        return Request.Builder().url("https://api.trakt.tv/scrobble/${action.name.lowercase()}")
            .header("trakt-api-version", "2").header("trakt-api-key", config.clientId.trim())
            .header("Authorization", "Bearer ${config.accessToken.trim()}")
            .post(body.toString().toRequestBody("application/json".toMediaType())).build()
    }
}
