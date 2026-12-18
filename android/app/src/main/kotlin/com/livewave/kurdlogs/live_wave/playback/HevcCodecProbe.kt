package com.livewave.kurdlogs.live_wave.playback

import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.os.Build

/**
 * Read-only list of decoders. Nothing here selects or configures a player.
 */
internal object HevcCodecProbe {
    fun list(mime: String): List<Map<String, Any?>> {
        val found = ArrayList<Map<String, Any?>>()
        val codecs = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
        for (info in codecs) {
            if (info.isEncoder) continue
            if (info.supportedTypes.none { it.equals(mime, ignoreCase = true) }) continue
            val capabilities = try {
                info.getCapabilitiesForType(mime)
            } catch (_: Exception) {
                null
            }
            val hardware = isHardware(info)
            found.add(
                mapOf(
                    "name" to info.name,
                    "mime" to mime,
                    "hardware" to hardware,
                    "profiles" to profileText(capabilities),
                ),
            )
        }
        return found
    }

    private fun isHardware(info: MediaCodecInfo): Boolean {
        val softwareName = isSoftwareName(info.name)
        if (Build.VERSION.SDK_INT >= 29) {
            if (info.isSoftwareOnly || softwareName) return false
            if (info.isHardwareAccelerated) return true
            return !softwareName
        }
        return !softwareName
    }

    private fun isSoftwareName(name: String): Boolean {
        val normalized = name.lowercase()
        return normalized.startsWith("omx.google.") ||
            normalized.startsWith("c2.android.") ||
            normalized.contains("software") ||
            normalized.contains(".sw.") ||
            normalized.contains("ffmpeg")
    }

    private fun profileText(capabilities: MediaCodecInfo.CodecCapabilities?): String {
        val levels = capabilities?.profileLevels ?: return ""
        return levels.take(6).joinToString("; ") { level ->
            "profile=${level.profile} level=${level.level}"
        }
    }
}
