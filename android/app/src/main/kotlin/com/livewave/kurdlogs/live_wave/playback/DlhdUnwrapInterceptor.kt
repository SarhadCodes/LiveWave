package com.livewave.kurdlogs.live_wave.playback

import java.io.IOException
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody

/**
 * Experimental: unwrap DLHD PNG/WebP HLS fragments into MPEG-TS for Media3.
 * Only installed on [ExoPlayerManager.DLHD_UNWRAP_OK_HTTP] (DLHD dembed path).
 */
internal class DlhdUnwrapInterceptor : Interceptor {
    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request().newBuilder()
            .removeHeader(HEADER)
            .build()

        val response = chain.proceed(request)
        val body = response.body ?: return response
        val bytes = body.bytes()

        // Playlists stay as-is (no cache-bust — that caused freeze/play loops).
        if (looksLikePlaylist(bytes)) {
            return response.newBuilder()
                .body(bytes.toResponseBody(body.contentType()))
                .build()
        }

        // Already MPEG-TS — pass through.
        if (looksLikeTs(bytes)) {
            return response.newBuilder()
                .body(bytes.toResponseBody("video/mp2t".toMediaType()))
                .build()
        }

        val unwrapped = try {
            DlhdTsUnwrap.maybeUnwrap(bytes)
        } catch (_: Exception) {
            null
        }

        if (unwrapped != null && looksLikeTs(unwrapped)) {
            return response.newBuilder()
                .body(unwrapped.toResponseBody("video/mp2t".toMediaType()))
                .build()
        }

        // Never feed PNG/WebP to Media3 — that causes ParserException freezes.
        // Force a load retry instead.
        if (looksLikeWrappedContainer(bytes)) {
            throw IOException("DLHD segment unwrap failed (${bytes.size} bytes)")
        }

        return response.newBuilder()
            .body(bytes.toResponseBody(body.contentType()))
            .build()
    }

    private fun looksLikePlaylist(bytes: ByteArray): Boolean {
        val sample = bytes.copyOfRange(0, minOf(bytes.size, 64))
        return sample.toString(Charsets.UTF_8).contains("#EXTM3U")
    }

    private fun looksLikeTs(bytes: ByteArray): Boolean {
        return bytes.size >= 188 &&
            bytes[0] == 0x47.toByte() &&
            bytes[188] == 0x47.toByte()
    }

    private fun looksLikeWrappedContainer(bytes: ByteArray): Boolean {
        if (bytes.size < 12) return false
        val png = bytes[0] == 0x89.toByte() && bytes[1] == 0x50.toByte()
        val webp = asciiEquals(bytes, 0, "RIFF") && asciiEquals(bytes, 8, "WEBP")
        return png || webp
    }

    private fun asciiEquals(bytes: ByteArray, offset: Int, text: String): Boolean {
        if (offset + text.length > bytes.size) return false
        for (i in text.indices) {
            if (bytes[offset + i].toInt().toChar() != text[i]) return false
        }
        return true
    }

    companion object {
        const val HEADER = "X-Wave-Dlhd-Unwrap"
    }
}
