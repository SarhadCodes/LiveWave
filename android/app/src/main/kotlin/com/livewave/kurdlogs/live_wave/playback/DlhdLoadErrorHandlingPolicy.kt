package com.livewave.kurdlogs.live_wave.playback

import androidx.media3.exoplayer.upstream.DefaultLoadErrorHandlingPolicy
import androidx.media3.exoplayer.upstream.LoadErrorHandlingPolicy
import kotlin.math.min

/**
 * Aggressive in-place retries for DLHD segment/playlist failures.
 * Prefer retrying a single bad unwrap over rebuilding the whole live source.
 */
internal class DlhdLoadErrorHandlingPolicy :
    DefaultLoadErrorHandlingPolicy(/* minimumLoadableRetryCount= */ 12) {

    override fun getRetryDelayMsFor(
        loadErrorInfo: LoadErrorHandlingPolicy.LoadErrorInfo,
    ): Long {
        val n = loadErrorInfo.errorCount.coerceAtLeast(1)
        return min(400L * n, 3_000L)
    }

    override fun getMinimumLoadableRetryCount(dataType: Int): Int = 12
}
