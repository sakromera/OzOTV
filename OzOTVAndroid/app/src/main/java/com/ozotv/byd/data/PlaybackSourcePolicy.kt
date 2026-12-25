package com.ozotv.byd.data

import okhttp3.HttpUrl.Companion.toHttpUrlOrNull

internal object PlaybackSourcePolicy {
    fun liveHlsRetry(
        originalUrl: String,
        xtreamHlsUrl: String?,
        responseUrl: String?,
        contentType: String?
    ): String? {
        if (isHlsUrl(originalUrl)) return null
        val mime = contentType?.substringBefore(';')?.trim()?.lowercase()
        if (isHlsUrl(responseUrl) || mime in setOf(
                "application/vnd.apple.mpegurl", "application/x-mpegurl",
                "application/mpegurl", "audio/mpegurl", "audio/x-mpegurl"
            )
        ) return originalUrl

        return xtreamHlsUrl ?: when (mime) {
            "text/html", "application/json", "application/xml", "text/xml" -> null
            else -> originalUrl
        }
    }

    private fun isHlsUrl(url: String?): Boolean =
        url?.toHttpUrlOrNull()?.pathSegments?.lastOrNull()?.endsWith(".m3u8", ignoreCase = true) == true

    /** [message] is an English key for translation. */
    data class Failure(val message: String, val retryable: Boolean, val httpStatus: Int? = null)

    fun failure(httpStatus: Int?, invalidFormat: Boolean): Failure = when {
        httpStatus == 401 || httpStatus == 403 ->
            Failure(/* l10n */ "The provider denied access to this stream. Check your account or try another channel.", false, httpStatus)
        httpStatus == 404 || httpStatus == 410 ->
            Failure(/* l10n */ "This stream is no longer available from the provider.", false, httpStatus)
        httpStatus != null ->
            Failure(/* l10n */ "The provider could not load this stream.", httpStatus == 408 || httpStatus == 429 || httpStatus in 500..599, httpStatus)
        invalidFormat ->
            Failure(/* l10n */ "The provider response could not be played as video or live audio. Try another channel.", false)
        else ->
            Failure(/* l10n */ "Could not load the stream. Check the connection and try again.", true)
    }
}
