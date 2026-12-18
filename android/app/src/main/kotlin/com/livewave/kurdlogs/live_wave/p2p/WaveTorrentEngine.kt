package com.livewave.kurdlogs.live_wave.p2p

import android.content.Context
import android.util.Log
import com.frostwire.jlibtorrent.SessionManager
import com.frostwire.jlibtorrent.SettingsPack
import com.frostwire.jlibtorrent.swig.storage_mode_t
import java.io.File

/**
 * Native P2P engine powered by jlibtorrent.
 */
class WaveTorrentEngine(private val context: Context) {
    private val TAG = "WaveTorrentEngine"
    private val sessionManager = SessionManager()

    init {
        initializeSession()
    }

    private fun initializeSession() {
        val storageDir = File(context.filesDir, "torrents")
        if (!storageDir.exists()) storageDir.mkdirs()

        Log.d(TAG, "Attempting to initialize session manager...")
        
        // Correct approach for libtorrent 2.x
        // SessionManager.start() handles default parameters or requires SessionParams
        sessionManager.start()
        Log.i(TAG, "SessionManager.start() called successfully.")
    }

    fun getSessionManager(): SessionManager = sessionManager

    fun dispose() {
        sessionManager.stop()
    }
}
