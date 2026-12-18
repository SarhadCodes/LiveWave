package com.livewave.kurdlogs.live_wave

import android.app.PictureInPictureParams
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.util.Log
import android.util.Rational
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.webkit.WebView
import androidx.activity.OnBackPressedCallback
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterShellArgs
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private val tag = "MainActivity"
    private var playerBackChannel: MethodChannel? = null
    private var wavePipChannel: MethodChannel? = null
    private var wavePipEnabled = false
    private var iptvExoPlugin: com.livewave.kurdlogs.live_wave.playback.IptvExoPlayerPlugin? = null
    private var waveMusicPlugin: com.livewave.kurdlogs.live_wave.music.WaveMusicPlayerPlugin? = null

    private val playerBackCallback = object : OnBackPressedCallback(false) {
        override fun handleOnBackPressed() {
            playerBackChannel?.invokeMethod("onBackPressed", null)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        // WSA's GPU is "Subsystem OpenGL ES Translator". Flutter 3.47 Impeller
        // starts both Vulkan and OpenGLES there, which leaves previous routes
        // (Home under Settings), ghost cards, and dead hit targets.
        // Real phones/TVs keep Impeller. This does not change layout or navigation.
        if (WsaCompat.isWindowsSubsystemForAndroid()) {
            intent.putExtra(FlutterShellArgs.ARG_KEY_TOGGLE_IMPELLER, false)
            Log.i(tag, "WSA detected — disabling Impeller (Skia GLES), hardware acceleration stays on")
        }
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    }

    private fun getMacAddress(): String {
        try {
            val preferred = listOf("eth0", "wlan0", "en0", "en1")
            val interfaces = java.net.NetworkInterface.getNetworkInterfaces()
            var fallback: String? = null

            while (interfaces.hasMoreElements()) {
                val nif = interfaces.nextElement()
                if (nif.isLoopback) continue
                val mac = nif.hardwareAddress ?: continue
                if (mac.isEmpty()) continue

                val formatted = mac.joinToString(":") { byte ->
                    String.format("%02X", byte)
                }

                if (formatted == "02:00:00:00:00:00" || formatted.startsWith("02:00:00")) {
                    continue
                }

                if (preferred.contains(nif.name.lowercase())) {
                    Log.d(tag, "MAC from ${nif.name}: $formatted")
                    return formatted
                }
                if (fallback == null) fallback = formatted
            }

            if (fallback != null && !fallback.startsWith("02:00:00")) {
                return fallback
            }

            val androidId = android.provider.Settings.Secure.getString(
                contentResolver,
                android.provider.Settings.Secure.ANDROID_ID,
            )
            return androidId ?: "unknown"
        } catch (e: Exception) {
            Log.e(tag, "getMacAddress failed: ${e.message}")
            return "unknown"
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        val utilsChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.livewave.player/utils",
        )
        utilsChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "getCookies" -> {
                    val url = call.argument<String>("url")
                    val cookieManager = android.webkit.CookieManager.getInstance()
                    result.success(cookieManager.getCookie(url))
                }
                "getMacAddress" -> result.success(getMacAddress())
                "listVideoDecoders" -> {
                    val mime = call.argument<String>("mime") ?: "video/hevc"
                    try {
                        result.success(
                            com.livewave.kurdlogs.live_wave.playback.HevcCodecProbe.list(mime),
                        )
                    } catch (e: Exception) {
                        Log.e(tag, "Decoder list failed: ${e.message}")
                        result.error("decoder_list", "Could not list decoders", null)
                    }
                }
                "shareInspectorReports" -> {
                    val jsonPath = call.argument<String>("jsonPath")
                    val textPath = call.argument<String>("textPath")
                    if (jsonPath.isNullOrBlank() || textPath.isNullOrBlank()) {
                        result.error("invalid_report", "Report path required", null)
                    } else {
                        try {
                            val json = java.io.File(jsonPath)
                            val text = java.io.File(textPath)
                            val root = java.io.File(cacheDir, "player_inspector").canonicalFile
                            val jsonOk = json.canonicalFile.path == root.path ||
                                json.canonicalFile.path.startsWith(root.path + java.io.File.separator)
                            val textOk = text.canonicalFile.path == root.path ||
                                text.canonicalFile.path.startsWith(root.path + java.io.File.separator)
                            if (!jsonOk || !textOk || !json.isFile || !text.isFile) {
                                result.error("invalid_report", "Report path rejected", null)
                            } else {
                                val authority = "$packageName.playerinspector"
                                val jsonUri = androidx.core.content.FileProvider.getUriForFile(
                                    this,
                                    authority,
                                    json,
                                )
                                val textUri = androidx.core.content.FileProvider.getUriForFile(
                                    this,
                                    authority,
                                    text,
                                )
                                val share = android.content.Intent(android.content.Intent.ACTION_SEND_MULTIPLE).apply {
                                    type = "*/*"
                                    putParcelableArrayListExtra(
                                        android.content.Intent.EXTRA_STREAM,
                                        arrayListOf(jsonUri, textUri),
                                    )
                                    addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                }
                                val chooser = android.content.Intent.createChooser(share, "Wave player report")
                                chooser.addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                                startActivity(chooser)
                                result.success(true)
                            }
                        } catch (e: Exception) {
                            Log.e(tag, "Inspector share failed: ${e.message}")
                            result.error("share_failed", "Could not open the share sheet", null)
                        }
                    }
                }
                "openExternalPlayer" -> {
                    val url = call.argument<String>("url")
                    val title = call.argument<String>("title") ?: "Live TV"
                    if (!url.isNullOrBlank()) {
                        try {
                            val intent = android.content.Intent(android.content.Intent.ACTION_VIEW).apply {
                                if (url.startsWith("magnet:")) {
                                    data = android.net.Uri.parse(url)
                                } else {
                                    setDataAndType(android.net.Uri.parse(url), "video/*")
                                }
                                putExtra("title", title)
                                addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            Log.e(tag, "Failed to launch external player: ${e.message}")
                            result.error("LAUNCH_ERROR", e.message, null)
                        }
                    } else {
                        result.error("INVALID_URL", "URL is empty", null)
                    }
                }
                else -> result.notImplemented()
            }
        }

        playerBackChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.livewave.player/back",
        )
        playerBackChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "setBackInterceptorEnabled" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    playerBackCallback.isEnabled = enabled
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        onBackPressedDispatcher.addCallback(this, playerBackCallback)

        wavePipChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.livewave.wave/pip",
        )
        wavePipChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "setEnabled" -> {
                    wavePipEnabled = call.arguments as? Boolean ?: false
                    updateWavePipParams()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        iptvExoPlugin = com.livewave.kurdlogs.live_wave.playback.IptvExoPlayerPlugin(
            applicationContext,
            flutterEngine,
        ).also { it.register() }

        waveMusicPlugin = com.livewave.kurdlogs.live_wave.music.WaveMusicPlayerPlugin(
            applicationContext,
            flutterEngine,
        ).also { it.register() }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        iptvExoPlugin?.unregister()
        iptvExoPlugin = null
        waveMusicPlugin?.unregister()
        waveMusicPlugin = null
        wavePipEnabled = false
        wavePipChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        enterWavePip()
    }

    override fun onPause() {
        super.onPause()
        if (isInPictureInPictureMode) {
            window.decorView.post { resumeWaveWebViews(window.decorView) }
        }
    }

    override fun onPictureInPictureModeChanged(
        isInPictureInPictureMode: Boolean,
        newConfig: Configuration,
    ) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        if (isInPictureInPictureMode) {
            window.decorView.post { resumeWaveWebViews(window.decorView) }
        }
        wavePipChannel?.invokeMethod("onPipChanged", isInPictureInPictureMode)
    }

    private fun updateWavePipParams() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return
        if (!packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)) return
        try {
            val params = PictureInPictureParams.Builder()
                .setAspectRatio(Rational(16, 9))
                .setAutoEnterEnabled(wavePipEnabled)
                .setSeamlessResizeEnabled(true)
                .build()
            setPictureInPictureParams(params)
        } catch (e: Exception) {
            Log.w(tag, "setPictureInPictureParams failed: ${e.message}")
        }
    }

    private fun enterWavePip() {
        if (!wavePipEnabled) return
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        if (isInPictureInPictureMode) return
        if (!packageManager.hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)) return
        try {
            val params = PictureInPictureParams.Builder()
                .setAspectRatio(Rational(16, 9))
                .build()
            enterPictureInPictureMode(params)
        } catch (e: Exception) {
            Log.w(tag, "enterPictureInPictureMode failed: ${e.message}")
        }
    }

    private fun resumeWaveWebViews(view: View) {
        if (view is WebView) {
            view.onResume()
            view.resumeTimers()
            return
        }
        if (view is ViewGroup) {
            for (i in 0 until view.childCount) {
                resumeWaveWebViews(view.getChildAt(i))
            }
        }
    }
}
