package com.livewave.kurdlogs.live_wave

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import com.livewave.kurdlogs.live_wave.p2p.WaveTorrentEngine
import com.livewave.kurdlogs.live_wave.p2p.WaveTorrentManager
import com.livewave.kurdlogs.live_wave.p2p.WaveLocalStreamServer
import java.io.File
import kotlinx.coroutines.*

class TorrentIntegrationTestReceiver : BroadcastReceiver() {

    private val TAG = "TorrentIntegrationTest"
    private val scope = CoroutineScope(Dispatchers.IO + Job())

    override fun onReceive(context: Context, intent: Intent) {
        Log.d(TAG, "onReceive triggered")
        if (intent.action == "com.livewave.TEST_TORRENT_INTEGRATION") {
            Log.d(TAG, "Starting Torrent Integration Test")
            runTest(context)
        }
    }

    private fun runTest(context: Context) {
        Log.d(TAG, "runTest called")
        // Use a persistent thread instead of scope.launch to avoid freezing
        Thread {
            try {
                Log.d(TAG, "Test thread started")
                val engine = WaveTorrentEngine(context)
                val torrentManager = WaveTorrentManager(engine)
                
                val infoHash = "dd8255ecdec7fc3396c2162799309228d4889c63" 
                val magnet = "magnet:?xt=urn:btih:$infoHash&dn=Big+Buck+Bunny&tr=udp%3A%2F%2Ftracker.leechers-paradise.org%3A6969&tr=udp%3A%2F%2Ftracker.coppersurfer.tk%3A6969&tr=udp%3A%2F%2Ftracker.opentrackr.org%3A1337&tr=udp%3A%2F%2Fexplodie.org%3A6969&tr=udp%3A%2F%2Ftracker.internetwarriors.net%3A1337&tr=udp%3A%2F%2Ftracker.glotorrents.com%3A6969&tr=udp%3A%2F%2Ftracker.skyts.net%3A6969&tr=udp%3A%2F%2Ftracker.iamh.net%3A6969&tr=udp%3A%2F%2Ftracker.pirateparty.gr%3A6969&tr=udp%3A%2F%2Ftracker.vanitycore.co%3A6969"
                
                Log.d(TAG, "Adding torrent: $infoHash")
                val saveDir = File(context.filesDir, "test_torrents")
                val torrentHandle = torrentManager.startTorrent(magnet, saveDir)
                
                Log.d(TAG, "Waiting for metadata...")
                val ti = torrentManager.awaitMetadata(30000)
                if (ti == null) {
                    Log.e(TAG, "Metadata timeout")
                    return@Thread
                }
                Log.d(TAG, "Metadata acquired")

                val server = WaveLocalStreamServer(torrentManager)
                server.start()
                Log.d(TAG, "Server started on port: ${server.port}")

                val fileIndex = 0
                val url = server.serve(infoHash, torrentManager.listFiles()[fileIndex])
                Log.d(TAG, "Serving at $url")

                Thread.sleep(5000)

                server.stop()
                torrentManager.stopTorrent()
                Log.d(TAG, "Test finished successfully")

            } catch (e: Exception) {
                Log.e(TAG, "Test failed: ${e.message}", e)
            }
        }.start()
    }
}
