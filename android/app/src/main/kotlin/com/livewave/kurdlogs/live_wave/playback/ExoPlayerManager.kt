package com.livewave.kurdlogs.live_wave.playback

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.Surface
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.exoplayer.DecoderReuseEvaluation
import androidx.media3.exoplayer.analytics.AnalyticsListener
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.DefaultLoadControl
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.hls.DefaultHlsExtractorFactory
import androidx.media3.exoplayer.hls.HlsMediaSource
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.MediaSource
import androidx.media3.exoplayer.trackselection.DefaultTrackSelector
import androidx.media3.extractor.DefaultExtractorsFactory
import androidx.media3.extractor.ts.DefaultTsPayloadReaderFactory
import androidx.media3.extractor.ts.TsExtractor
import io.flutter.view.TextureRegistry.SurfaceTextureEntry
import okhttp3.OkHttpClient
import java.util.concurrent.TimeUnit

/**
 * Single ExoPlayer instance for IPTV live + VOD.
 * FastTvLitePlus-style: one player, one texture, OkHttp + HLS for live.
 */
internal class ExoPlayerManager(
    private val context: Context,
    private val textureEntry: SurfaceTextureEntry,
    private val eventSink: () -> EventSink?,
) {
    interface EventSink {
        fun success(payload: Map<String, Any?>)
    }

    private val tag = "IptvExo_${textureEntry.id()}"
    private val mainHandler = Handler(Looper.getMainLooper())

    private var surface: Surface? = null
    private var surfaceAttached = false
    private var firstFrameRendered = false
    private var lastUrl: String? = null
    private var lastHeaders: Map<String, String>? = null
    private var lastSubtitleUrl: String? = null
    private var lastMode: String = MODE_LIVE

    private var bufferingStartedAtMs: Long = 0L
    private var readyWithoutFrameRunnable: Runnable? = null
    /** Experimental DLHD dembed path — soft stall recovery only. */
    private var dlhdUnwrapMode = false
    private var lastDlhdHardReloadAtMs: Long = 0L
    private var dlhdConsecutiveErrors: Int = 0

    private val watchdogRunnable = object : Runnable {
        override fun run() {
            checkWatchdog()
            mainHandler.postDelayed(this, WATCHDOG_INTERVAL_MS)
        }
    }

    val exoPlayer: ExoPlayer

    private val playerListener = object : Player.Listener {
        override fun onPlaybackStateChanged(state: Int) {
            val name = stateName(state)
            log("STATE_$name")
            emit("stateChanged", mapOf("state" to name))

            when (state) {
                Player.STATE_READY -> {
                    dlhdConsecutiveErrors = 0
                    scheduleReadyWithoutFrameCheck()
                }
                Player.STATE_BUFFERING -> {
                    if (bufferingStartedAtMs == 0L) {
                        bufferingStartedAtMs = System.currentTimeMillis()
                    }
                    emit("bufferingStart", emptyMap())
                }
                Player.STATE_ENDED -> {
                    cancelReadyWithoutFrameCheck()
                    bufferingStartedAtMs = 0L
                    // Live streams shouldn't end — soft recover first.
                    if (dlhdUnwrapMode && lastMode == MODE_LIVE) {
                        mainHandler.post { softReprepareDlhd("ended") }
                    }
                }
                Player.STATE_IDLE -> {
                    cancelReadyWithoutFrameCheck()
                    bufferingStartedAtMs = 0L
                }
            }
        }

        override fun onIsPlayingChanged(isPlaying: Boolean) {
            if (isPlaying) {
                bufferingStartedAtMs = 0L
                dlhdConsecutiveErrors = 0
                emit("playing", emptyMap())
            }
        }

        override fun onRenderedFirstFrame() {
            firstFrameRendered = true
            dlhdConsecutiveErrors = 0
            cancelReadyWithoutFrameCheck()
            log("First frame rendered")
            emit("firstFrameRendered", emptyMap())
        }

        override fun onVideoSizeChanged(videoSize: VideoSize) {
            if (videoSize.width > 0 && videoSize.height > 0) {
                updateSurfaceBufferSize(videoSize.width, videoSize.height)
                log("Video size changed ${videoSize.width}x${videoSize.height}")
                emit(
                    "videoSize",
                    mapOf(
                        "width" to videoSize.width,
                        "height" to videoSize.height,
                    ),
                )
            }
        }

        override fun onPlayerError(error: PlaybackException) {
            log("Player error: ${error.errorCodeName} ${error.message}")
            if (dlhdUnwrapMode && lastMode == MODE_LIVE) {
                dlhdConsecutiveErrors++
                // Soft recover first — hard reload every error freezes for seconds.
                mainHandler.post { recoverDlhdAfterError(error) }
                // Only notify Flutter after repeated failures (avoid restart storms).
                if (dlhdConsecutiveErrors >= 4) {
                    emit("exception", mapOf("error" to (error.message ?: "playback_error")))
                }
                return
            }
            emit("exception", mapOf("error" to (error.message ?: "playback_error")))
        }
    }

    private var videoDecoderName: String? = null
    private var audioDecoderName: String? = null
    private var videoDecoderInitMs: Long? = null
    private var droppedVideoFrames: Long = 0
    private var lastAudioUnderrun: String? = null
    private var lastRendererError: String? = null
    private var lastDecoderFallback: String? = null

    /** Observe-only. Does not change renderers, load control, or track selection. */
    private val analyticsListener = object : AnalyticsListener {
        override fun onVideoDecoderInitialized(
            eventTime: AnalyticsListener.EventTime,
            decoderName: String,
            initializedTimestampMs: Long,
            initializationDurationMs: Long,
        ) {
            val previous = videoDecoderName
            videoDecoderName = decoderName
            videoDecoderInitMs = initializationDurationMs
            emit(
                "videoDecoder",
                mapOf(
                    "name" to decoderName,
                    "initMs" to initializationDurationMs,
                ),
            )
            if (previous != null && previous != decoderName) {
                lastDecoderFallback = "video: $previous -> $decoderName"
                emit(
                    "decoderFallback",
                    mapOf(
                        "kind" to "video",
                        "from" to previous,
                        "to" to decoderName,
                    ),
                )
            }
        }

        override fun onAudioDecoderInitialized(
            eventTime: AnalyticsListener.EventTime,
            decoderName: String,
            initializedTimestampMs: Long,
            initializationDurationMs: Long,
        ) {
            val previous = audioDecoderName
            audioDecoderName = decoderName
            emit(
                "audioDecoder",
                mapOf(
                    "name" to decoderName,
                    "initMs" to initializationDurationMs,
                ),
            )
            if (previous != null && previous != decoderName) {
                lastDecoderFallback = "audio: $previous -> $decoderName"
                emit(
                    "decoderFallback",
                    mapOf(
                        "kind" to "audio",
                        "from" to previous,
                        "to" to decoderName,
                    ),
                )
            }
        }

        override fun onDroppedVideoFrames(
            eventTime: AnalyticsListener.EventTime,
            droppedFrames: Int,
            elapsedMs: Long,
        ) {
            droppedVideoFrames += droppedFrames.toLong()
            emit(
                "droppedFrames",
                mapOf(
                    "total" to droppedVideoFrames,
                    "latest" to droppedFrames,
                ),
            )
        }

        override fun onAudioUnderrun(
            eventTime: AnalyticsListener.EventTime,
            bufferSize: Int,
            bufferSizeMs: Long,
            elapsedSinceLastFeedMs: Long,
        ) {
            lastAudioUnderrun =
                "bufferSize=$bufferSize bufferMs=$bufferSizeMs elapsedMs=$elapsedSinceLastFeedMs"
            emit("audioUnderrun", mapOf("detail" to lastAudioUnderrun))
        }

        override fun onVideoInputFormatChanged(
            eventTime: AnalyticsListener.EventTime,
            format: Format,
            decoderReuseEvaluation: DecoderReuseEvaluation?,
        ) {
            emit(
                "inputFormat",
                mapOf(
                    "kind" to "video",
                    "mime" to format.sampleMimeType,
                    "codecs" to format.codecs,
                ),
            )
        }

        override fun onAudioInputFormatChanged(
            eventTime: AnalyticsListener.EventTime,
            format: Format,
            decoderReuseEvaluation: DecoderReuseEvaluation?,
        ) {
            emit(
                "inputFormat",
                mapOf(
                    "kind" to "audio",
                    "mime" to format.sampleMimeType,
                    "codecs" to format.codecs,
                ),
            )
        }

        override fun onVideoCodecError(
            eventTime: AnalyticsListener.EventTime,
            videoCodecError: Exception,
        ) {
            lastRendererError = videoCodecError.message ?: videoCodecError.javaClass.simpleName
            emit(
                "rendererError",
                mapOf("kind" to "video", "error" to lastRendererError),
            )
        }

        override fun onAudioCodecError(
            eventTime: AnalyticsListener.EventTime,
            audioCodecError: Exception,
        ) {
            lastRendererError = audioCodecError.message ?: audioCodecError.javaClass.simpleName
            Log.w(tag, "audio codec error", audioCodecError)
            emit(
                "rendererError",
                mapOf("kind" to "audio", "error" to lastRendererError),
            )
        }
    }

    init {
        log("Texture creation textureId=${textureEntry.id()}")
        emit("textureCreated", mapOf("textureId" to textureEntry.id()))

        val loadControl = DefaultLoadControl.Builder()
            // Deep buffer absorbs slow DLHD unwrap latency.
            .setBufferDurationsMs(40_000, 90_000, 3_500, 5_000)
            .setPrioritizeTimeOverSizeThresholds(true)
            .setBackBuffer(0, false)
            .build()

        // Prefer hardware. Live MPEG audio (Layer I/II reported as audio/mpeg) is the
        // exception: c2.android.mp3.decoder accepts the MIME, starts, then throws.
        // Leaving that MIME with no platform decoder lets the bundled FFmpeg
        // extension take the track. AAC and VOD keep the platform decoder.
        val renderersFactory = DefaultRenderersFactory(context)
            .setExtensionRendererMode(DefaultRenderersFactory.EXTENSION_RENDERER_MODE_ON)
            .setEnableDecoderFallback(true)
            .setMediaCodecSelector { mimeType, requiresSecureDecoder, requiresTunnelingDecoder ->
                if (bypassPlatformMpegAudioDecoder(lastMode, mimeType)) {
                    log("Live MPEG audio uses the FFmpeg extension")
                    emptyList()
                } else {
                    MediaCodecSelector.DEFAULT.getDecoderInfos(
                        mimeType,
                        requiresSecureDecoder,
                        requiresTunnelingDecoder,
                    )
                }
            }

        exoPlayer = ExoPlayer.Builder(context, renderersFactory)
            .setTrackSelector(DefaultTrackSelector(context))
            .setLoadControl(loadControl)
            .build()

        exoPlayer.addListener(playerListener)
        exoPlayer.addAnalyticsListener(analyticsListener)
        // Surface is attached only after Flutter Texture is mounted (attachSurface).
        mainHandler.postDelayed(watchdogRunnable, WATCHDOG_INTERVAL_MS)
    }

    /** Attach surface after Flutter Texture is in the widget tree. */
    fun attachSurface(): Boolean {
        attachSurfaceFromTexture()
        if (surfaceAttached && lastUrl != null) {
            log("attachSurface — replaying pending source")
            recoverMediaSource()
        }
        return surfaceAttached
    }

    private fun attachSurfaceFromTexture(force: Boolean = false) {
        try {
            if (force) {
                exoPlayer.clearVideoSurface()
                surface?.release()
                surface = null
                surfaceAttached = false
            }
            val surfaceTexture = textureEntry.surfaceTexture()
            if (surface == null) {
                val metrics = context.resources.displayMetrics
                surfaceTexture.setDefaultBufferSize(metrics.widthPixels, metrics.heightPixels)
                surface = Surface(surfaceTexture)
            }
            exoPlayer.setVideoSurface(surface)
            surfaceAttached = true
            log("Surface created and attached")
            emit("surfaceAttached", mapOf("textureId" to textureEntry.id()))
        } catch (e: Exception) {
            surfaceAttached = false
            log("Surface attach failed: ${e.message}")
            emit("exception", mapOf("error" to "surface_attach_failed"))
        }
    }

    fun setLiveSource(url: String, headers: Map<String, String>?) {
        resetDiagnostics()
        lastMode = MODE_LIVE
        lastUrl = url
        lastHeaders = headers
        lastSubtitleUrl = null
        firstFrameRendered = false
        bufferingStartedAtMs = 0L
        dlhdConsecutiveErrors = 0
        dlhdUnwrapMode = headers?.entries?.any {
            it.key.equals(DlhdUnwrapInterceptor.HEADER, ignoreCase = true) && it.value == "1"
        } == true

        if (!surfaceAttached) {
            log("setLiveSource deferred — surface not attached (will replay on attachSurface)")
            return
        }

        val hlsUrl = normalizeToHls(url)
        log("setLiveSource url=$url format=${liveFormatFor(url)} dlhd=$dlhdUnwrapMode")
        val mediaSource = when (liveFormatFor(url)) {
            LiveFormat.TS -> buildProgressiveTsMediaSource(url, headers)
            LiveFormat.HLS -> buildHlsMediaSource(hlsUrl, headers, liveResilient = dlhdUnwrapMode)
        }
        startPlayback(mediaSource)
    }

    private enum class LiveFormat { HLS, TS }

    private fun liveFormatFor(url: String): LiveFormat {
        return when {
            url.endsWith(".ts", ignoreCase = true) -> LiveFormat.TS
            url.endsWith(".m3u8", ignoreCase = true) -> LiveFormat.HLS
            else -> LiveFormat.HLS
        }
    }

    fun setVodSource(url: String, headers: Map<String, String>?, subtitleUrl: String?) {
        resetDiagnostics()
        lastMode = MODE_VOD
        lastUrl = url
        lastHeaders = headers
        lastSubtitleUrl = subtitleUrl
        firstFrameRendered = false
        bufferingStartedAtMs = 0L

        if (!surfaceAttached) {
            log("setVodSource deferred — surface not attached")
            return
        }

        log("setVodSource url=$url")
        val mediaSource = buildVodMediaSource(url, headers, subtitleUrl)
        startPlayback(mediaSource)
    }

    private fun startPlayback(mediaSource: MediaSource) {
        if (!surfaceAttached) {
            log("startPlayback blocked — no surface")
            return
        }
        cancelReadyWithoutFrameCheck()
        surface?.let { exoPlayer.setVideoSurface(it) }
        exoPlayer.setMediaSource(mediaSource, /* resetPosition= */ true)
        exoPlayer.prepare()
        exoPlayer.playWhenReady = true
        log("prepare() fast switch")
    }

    private fun buildHlsMediaSource(
        url: String,
        headers: Map<String, String>?,
        liveResilient: Boolean = false,
    ): MediaSource {
        val okHttpFactory = createOkHttpFactory(url, headers)
        val hlsExtractorFactory = DefaultHlsExtractorFactory(
            DefaultTsPayloadReaderFactory.FLAG_ALLOW_NON_IDR_KEYFRAMES or
            DefaultTsPayloadReaderFactory.FLAG_DETECT_ACCESS_UNITS or
            DefaultTsPayloadReaderFactory.FLAG_IGNORE_SPLICE_INFO_STREAM,
            /* exposeCea608WhenMissingDeclarations= */ true,
        )
        val factory = HlsMediaSource.Factory(okHttpFactory)
            .setExtractorFactory(hlsExtractorFactory)
            // Chunkless prep is enabled only for DLHD; general live streams (e.g. HEVC/MP2)
            // must parse chunks so formats and tracks are detected properly.
            .setAllowChunklessPreparation(liveResilient)
        if (liveResilient) {
            // Retry bad/unwrapped segments in-place — never escalate to a full
            // source rebuild on the first failure.
            factory.setLoadErrorHandlingPolicy(DlhdLoadErrorHandlingPolicy())
        }
        val itemBuilder = MediaItem.Builder().setUri(url)
        if (liveResilient) {
            // Stay well behind live edge so PNG unwrap latency doesn't underrun.
            // Speed locked to 1.0 — catch-up seeks were freeze/play loops.
            itemBuilder.setLiveConfiguration(
                MediaItem.LiveConfiguration.Builder()
                    .setTargetOffsetMs(28_000)
                    .setMinOffsetMs(12_000)
                    .setMaxOffsetMs(90_000)
                    .setMaxPlaybackSpeed(1.0f)
                    .setMinPlaybackSpeed(1.0f)
                    .build(),
            )
        }
        return factory.createMediaSource(itemBuilder.build())
    }

    /** MPEG-TS progressive fallback for .ts live URLs (redirect/token providers). */
    private fun buildProgressiveTsMediaSource(
        url: String,
        headers: Map<String, String>?,
    ): MediaSource {
        val okHttpFactory = createOkHttpFactory(url, headers)
        val extractorsFactory = DefaultExtractorsFactory()
            .setTsExtractorFlags(DefaultTsPayloadReaderFactory.FLAG_ALLOW_NON_IDR_KEYFRAMES)
            .setTsExtractorMode(TsExtractor.MODE_MULTI_PMT)
        return DefaultMediaSourceFactory(context, extractorsFactory)
            .setDataSourceFactory(okHttpFactory)
            .createMediaSource(MediaItem.fromUri(Uri.parse(url)))
    }

    private fun createOkHttpFactory(
        url: String,
        headers: Map<String, String>?,
    ): OkHttpDataSource.Factory {
        val userAgent = headers?.get("User-Agent") ?: DEFAULT_USER_AGENT
        val props = buildRequestProperties(url, headers)
        val unwrap = props.keys.any { it.equals(DlhdUnwrapInterceptor.HEADER, ignoreCase = true) } &&
            props.entries.any {
                it.key.equals(DlhdUnwrapInterceptor.HEADER, ignoreCase = true) && it.value == "1"
            }
        // Never send the internal marker to the CDN.
        props.keys.filter { it.equals(DlhdUnwrapInterceptor.HEADER, ignoreCase = true) }
            .toList()
            .forEach { props.remove(it) }
        val client = if (unwrap) DLHD_UNWRAP_OK_HTTP else SHARED_OK_HTTP
        if (unwrap) {
            log("DLHD unwrap OkHttp enabled for ${url.take(80)}")
        }
        return OkHttpDataSource.Factory(client)
            .setUserAgent(userAgent)
            .setDefaultRequestProperties(props)
    }

    private fun buildVodMediaSource(
        url: String,
        headers: Map<String, String>?,
        subtitleUrl: String?,
    ): MediaSource {
        val looksLikeHls = url.contains(".m3u8", ignoreCase = true) ||
            url.contains("/v1/proxy", ignoreCase = true)
        val okHttpFactory = createOkHttpFactory(url, headers)

        val builder = MediaItem.Builder().setUri(url)
        // Proxy HLS URLs do not end in .m3u8, so the default extractor sniff
        // treats the playlist as an unknown container. Declare HLS so playlist
        // and segment requests share this OkHttp factory and its headers.
        if (looksLikeHls) {
            builder.setMimeType(MimeTypes.APPLICATION_M3U8)
        }
        if (!subtitleUrl.isNullOrEmpty()) {
            builder.setSubtitleConfigurations(
                listOf(
                    MediaItem.SubtitleConfiguration.Builder(Uri.parse(subtitleUrl))
                        .setMimeType(MimeTypes.APPLICATION_SUBRIP)
                        .setLanguage("ku")
                        .setSelectionFlags(C.SELECTION_FLAG_DEFAULT)
                        .build(),
                ),
            )
        }

        return DefaultMediaSourceFactory(context)
            .setDataSourceFactory(okHttpFactory)
            .createMediaSource(builder.build())
    }

    fun pause() {
        exoPlayer.playWhenReady = false
    }

    fun resume() {
        exoPlayer.playWhenReady = true
    }

    fun seekTo(positionMs: Long) {
        exoPlayer.seekTo(positionMs)
    }

    /** Retry HTTP / MediaSource only — ExoPlayer instance preserved. */
    fun retrySource() {
        log("retrySource")
        recoverMediaSource()
    }

    /** Stall watchdog recovery — clear and re-prepare, keep ExoPlayer. */
    fun recoverMediaSource() {
        log("recoverMediaSource")
        val url = lastUrl ?: return
        when (lastMode) {
            MODE_LIVE -> setLiveSource(url, lastHeaders)
            MODE_VOD -> setVodSource(url, lastHeaders, lastSubtitleUrl)
        }
    }

    /** Reattach surface without recreating ExoPlayer. */
    fun recoverSurface() {
        log("recoverSurface")
        try {
            exoPlayer.stop()
            exoPlayer.clearVideoSurface()
        } catch (_: Exception) {
        }
        surfaceAttached = false
        surface?.release()
        surface = null
        attachSurfaceFromTexture(force = true)
        recoverMediaSource()
    }

    fun dispose() {
        mainHandler.removeCallbacks(watchdogRunnable)
        cancelReadyWithoutFrameCheck()
        try {
            exoPlayer.stop()
            exoPlayer.clearVideoSurface()
            exoPlayer.clearMediaItems()
            exoPlayer.release()
        } catch (_: Exception) {
        }
        surface?.release()
        surface = null
        surfaceAttached = false
        try {
            textureEntry.release()
        } catch (_: Exception) {
        }
        log("Surface destroyed — player disposed")
        emit("surfaceDestroyed", emptyMap())
    }

    private fun scheduleReadyWithoutFrameCheck() {
        cancelReadyWithoutFrameCheck()
        readyWithoutFrameRunnable = Runnable {
            if (!firstFrameRendered && exoPlayer.playbackState == Player.STATE_READY) {
                log("STATE_READY without first frame within ${READY_FRAME_TIMEOUT_MS}ms — recover surface then source")
                emit("readyWithoutFrame", emptyMap())
                recoverSurface()
            }
        }
        mainHandler.postDelayed(readyWithoutFrameRunnable!!, READY_FRAME_TIMEOUT_MS)
    }

    private fun cancelReadyWithoutFrameCheck() {
        readyWithoutFrameRunnable?.let { mainHandler.removeCallbacks(it) }
        readyWithoutFrameRunnable = null
    }

    private fun checkWatchdog() {
        if (bufferingStartedAtMs <= 0L) return
        val elapsed = System.currentTimeMillis() - bufferingStartedAtMs
        val stallMs = if (dlhdUnwrapMode) DLHD_STALL_BUFFERING_MS else STALL_BUFFERING_MS
        if (elapsed < stallMs) return

        log("Watchdog: buffering > ${stallMs}ms — recover (dlhd=$dlhdUnwrapMode)")
        bufferingStartedAtMs = 0L
        emit("stallDetected", mapOf("reason" to "buffering", "dlhd" to dlhdUnwrapMode))
        if (dlhdUnwrapMode) {
            // Soft reprepare first — hard reload clears the buffer and feels like a freeze.
            softReprepareDlhd("stall")
        } else {
            recoverMediaSource()
        }
    }

    /** Soft recover first; hard reload only after repeated failures. */
    private fun recoverDlhdAfterError(error: PlaybackException) {
        bufferingStartedAtMs = 0L
        if (dlhdConsecutiveErrors <= 2) {
            softReprepareDlhd("player_error:${error.errorCodeName}")
            return
        }
        maybeHardReloadDlhd("player_error")
    }

    /** Keep ExoPlayer instance; swap media source without a full reset when possible. */
    private fun softReprepareDlhd(reason: String) {
        log("DLHD soft reprepare after $reason (n=$dlhdConsecutiveErrors)")
        try {
            val url = lastUrl ?: run {
                maybeHardReloadDlhd(reason)
                return
            }
            val mediaSource = buildHlsMediaSource(
                normalizeToHls(url),
                lastHeaders,
                liveResilient = true,
            )
            exoPlayer.setMediaSource(mediaSource, /* resetPosition= */ false)
            exoPlayer.prepare()
            exoPlayer.playWhenReady = true
        } catch (e: Exception) {
            log("DLHD soft recover failed: ${e.message}")
            maybeHardReloadDlhd(reason)
        }
    }

    /** Debounced hard reload — repeated recoveries clear the buffer and freeze. */
    private fun maybeHardReloadDlhd(reason: String) {
        val now = System.currentTimeMillis()
        if (now - lastDlhdHardReloadAtMs < DLHD_HARD_RELOAD_COOLDOWN_MS) {
            log("DLHD $reason — reload skipped (cooldown)")
            return
        }
        lastDlhdHardReloadAtMs = now
        log("DLHD $reason — hard reload source")
        recoverMediaSource()
    }

    private fun updateSurfaceBufferSize(width: Int, height: Int) {
        if (width <= 0 || height <= 0) return
        try {
            textureEntry.surfaceTexture().setDefaultBufferSize(width, height)
        } catch (e: Exception) {
            log("setDefaultBufferSize failed: ${e.message}")
        }
    }

    fun diagnosticSnapshot(): Map<String, Any?> {
        return try {
            val video = exoPlayer.videoFormat
            val audio = exoPlayer.audioFormat
            val ahead = (exoPlayer.bufferedPosition - exoPlayer.currentPosition).coerceAtLeast(0L)
            mapOf(
                "state" to stateName(exoPlayer.playbackState),
                "isPlaying" to exoPlayer.isPlaying,
                "speed" to exoPlayer.playbackParameters.speed,
                "bufferAheadMs" to ahead,
                "videoWidth" to exoPlayer.videoSize.width,
                "videoHeight" to exoPlayer.videoSize.height,
                "videoMime" to video?.sampleMimeType,
                "videoCodecs" to video?.codecs,
                "videoFrameRate" to metricFloat(video?.frameRate),
                "videoBitrate" to metricInt(video?.bitrate),
                "audioMime" to audio?.sampleMimeType,
                "audioCodecs" to audio?.codecs,
                "videoDecoder" to videoDecoderName,
                "audioDecoder" to audioDecoderName,
                "videoDecoderInitMs" to videoDecoderInitMs,
                "droppedVideoFrames" to droppedVideoFrames,
                "audioUnderrun" to lastAudioUnderrun,
                "rendererError" to lastRendererError,
                "decoderFallback" to lastDecoderFallback,
            )
        } catch (_: Exception) {
            mapOf("error" to "snapshot_failed")
        }
    }

    private fun resetDiagnostics() {
        videoDecoderName = null
        audioDecoderName = null
        videoDecoderInitMs = null
        droppedVideoFrames = 0
        lastAudioUnderrun = null
        lastRendererError = null
        lastDecoderFallback = null
    }

    private fun metricInt(value: Int?): Int? {
        if (value == null || value == Format.NO_VALUE || value < 0) return null
        return value
    }

    private fun metricFloat(value: Float?): Float? {
        if (value == null || value <= 0f) return null
        return value
    }

    private fun emit(event: String, data: Map<String, Any?>) {
        mainHandler.post {
            val payload = HashMap<String, Any?>()
            payload["event"] = event
            payload.putAll(data)
            eventSink()?.success(payload)
        }
    }

    private fun log(message: String) {
        Log.i(tag, message)
    }

    private fun stateName(state: Int): String = when (state) {
        Player.STATE_IDLE -> "IDLE"
        Player.STATE_BUFFERING -> "BUFFERING"
        Player.STATE_READY -> "READY"
        Player.STATE_ENDED -> "ENDED"
        else -> "UNKNOWN"
    }

    companion object {
        const val MODE_LIVE = "live"
        const val MODE_VOD = "vod"
        const val DEFAULT_USER_AGENT = "IPTV Smarters Pro"

        private const val READY_FRAME_TIMEOUT_MS = 5_000L
        private const val STALL_BUFFERING_MS = 20_000L
        /** Only treat as stall after a very long continuous buffer (unwrap is slow). */
        private const val DLHD_STALL_BUFFERING_MS = 60_000L
        private const val DLHD_HARD_RELOAD_COOLDOWN_MS = 40_000L
        private const val WATCHDOG_INTERVAL_MS = 5_000L

        val SHARED_OK_HTTP: OkHttpClient by lazy {
            OkHttpClient.Builder()
                .connectTimeout(15, TimeUnit.SECONDS)
                .readTimeout(45, TimeUnit.SECONDS)
                .writeTimeout(45, TimeUnit.SECONDS)
                .followRedirects(true)
                .followSslRedirects(true)
                .retryOnConnectionFailure(true)
                .build()
        }

        /** Experimental DLHD-only client — removable with DlhdUnwrapInterceptor. */
        val DLHD_UNWRAP_OK_HTTP: OkHttpClient by lazy {
            val dispatcher = okhttp3.Dispatcher().apply {
                maxRequests = 64
                maxRequestsPerHost = 24
            }
            SHARED_OK_HTTP.newBuilder()
                .dispatcher(dispatcher)
                .connectTimeout(10, TimeUnit.SECONDS)
                .readTimeout(25, TimeUnit.SECONDS)
                .retryOnConnectionFailure(true)
                .addInterceptor(DlhdUnwrapInterceptor())
                .build()
        }

        /**
         * Live fMP4 audio with object type 0x6B is MPEG-1 Layer II, but Media3
         * reports it as audio/mpeg. The platform MP3 decoder starts and then fails.
         * VOD and every other MIME keep the platform decoder.
         */
        fun bypassPlatformMpegAudioDecoder(mode: String, mimeType: String?): Boolean {
            if (mode != MODE_LIVE || mimeType == null) return false
            return mimeType == MimeTypes.AUDIO_MPEG ||
                mimeType == MimeTypes.AUDIO_MPEG_L1 ||
                mimeType == MimeTypes.AUDIO_MPEG_L2
        }

        /** Live IPTV always uses HLS — normalize .ts URLs to .m3u8. */
        fun normalizeToHls(url: String): String {
            val trimmed = url.trim()
            if (trimmed.endsWith(".ts", ignoreCase = true)) {
                return trimmed.dropLast(3) + "m3u8"
            }
            return trimmed
        }

        fun buildRequestProperties(
            url: String,
            headers: Map<String, String>?,
        ): HashMap<String, String> {
            val props = HashMap<String, String>()
            headers?.forEach { (key, value) -> props[key] = value }

            if (!props.containsKey("Accept")) props["Accept"] = "*/*"
            if (!props.keys.any { it.equals("Accept-Encoding", ignoreCase = true) }) {
                props["Accept-Encoding"] = "identity"
            }

            if (!props.keys.any { it.equals("Referer", ignoreCase = true) }) {
                try {
                    val uri = Uri.parse(url)
                    val port = if (uri.port > 0) ":${uri.port}" else ""
                    props["Referer"] = "${uri.scheme}://${uri.host}$port/"
                } catch (_: Exception) {
                }
            }

            val cookieManager = android.webkit.CookieManager.getInstance()
            val cookies = cookieManager.getCookie(url)
            if (!cookies.isNullOrEmpty() && !props.containsKey("Cookie")) {
                props["Cookie"] = cookies
            }

            return props
        }
    }
}
