package com.livewave.kurdlogs.live_wave.p2p

import android.util.Log
import com.frostwire.jlibtorrent.Priority
import com.frostwire.jlibtorrent.Sha1Hash
import com.frostwire.jlibtorrent.TorrentHandle
import com.frostwire.jlibtorrent.TorrentInfo
import com.frostwire.jlibtorrent.swig.torrent_flags_t
import java.io.File

/** Describes one file inside a torrent, using torrent-global offsets. */
data class WaveTorrentFile(
    val index: Int,
    val path: String,
    val size: Long,
    val torrentOffset: Long,
)

class WaveTorrentException(message: String) : Exception(message)

/**
 * Magnet ingestion, metadata, file selection and piece geometry.
 * Every jlibtorrent call here was checked against javap output for 2.1.2.0.
 */
class WaveTorrentManager(private val engine: WaveTorrentEngine) {
    private val tag = "WaveTorrentManager"

    @Volatile var handle: TorrentHandle? = null
        private set
    @Volatile var saveDir: File? = null
        private set

    fun getEngine(): WaveTorrentEngine = engine

    /** Returns the 40-char hex info-hash from a magnet URI, or throws on invalid input. */
    fun parseInfoHash(magnet: String): String {
        val m = Regex("xt=urn:btih:([0-9a-fA-F]{40})(?:&|$)").find(magnet)
            ?: throw WaveTorrentException("Invalid magnet: no 40-char hex btih")
        return m.groupValues[1].lowercase()
    }

    /** Starts (or reuses) the torrent for [magnet]. Must not be called on the main thread. */
    fun startTorrent(magnet: String, saveDir: File): TorrentHandle {
        val hash = parseInfoHash(magnet)
        val session = engine.getSessionManager()
        session.find(Sha1Hash(hash))?.let { existing ->
            if (existing.isValid) {
                handle = existing
                this.saveDir = saveDir
                return existing
            }
        }
        saveDir.mkdirs()
        session.download(magnet, saveDir, torrent_flags_t())
        val h = session.find(Sha1Hash(hash))
            ?: throw WaveTorrentException("Torrent was not added to the session")
        handle = h
        this.saveDir = saveDir
        return h
    }

    /** Polls until metadata is available. Returns null on timeout. */
    fun awaitMetadata(timeoutMs: Long): TorrentInfo? {
        val h = handle ?: throw WaveTorrentException("No active torrent")
        val deadline = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < deadline) {
            val ti: TorrentInfo? = try { h.torrentFile() } catch (e: Exception) { null }
            if (ti != null && ti.isValid) return ti
            Thread.sleep(250)
        }
        return null
    }

    fun listFiles(): List<WaveTorrentFile> {
        val ti = metadata() ?: throw WaveTorrentException("Metadata not available yet")
        val fs = ti.files()
        return (0 until ti.numFiles()).map { i ->
            WaveTorrentFile(i, fs.filePath(i), fs.fileSize(i), fs.fileOffset(i))
        }
    }

    fun metadata(): TorrentInfo? {
        val h = handle ?: return null
        return try { h.torrentFile() } catch (e: Exception) { null }
    }

    fun pieceLength(): Int = metadata()?.pieceLength() ?: throw WaveTorrentException("No metadata")
    fun numPieces(): Int = metadata()?.numPieces() ?: throw WaveTorrentException("No metadata")
    fun pieceSize(piece: Int): Int = metadata()?.pieceSize(piece) ?: throw WaveTorrentException("No metadata")

    /** Validates [fileIndex] and downloads only that file. */
    fun selectFile(fileIndex: Int): WaveTorrentFile {
        val files = listFiles()
        if (fileIndex < 0 || fileIndex >= files.size) {
            throw WaveTorrentException("File index $fileIndex out of range 0..${files.size - 1}")
        }
        val h = handle ?: throw WaveTorrentException("No active torrent")
        val priorities = Priority.array(Priority.IGNORE, files.size)
        priorities[fileIndex] = Priority.NORMAL
        h.prioritizeFiles(priorities)
        return files[fileIndex]
    }

    fun havePiece(piece: Int): Boolean = handle?.havePiece(piece) ?: false

    fun requestPiece(piece: Int, deadlineMs: Int) {
        handle?.setPieceDeadline(piece, deadlineMs)
    }

    fun resetPiece(piece: Int) {
        handle?.resetPieceDeadline(piece)
    }

    fun stopTorrent() {
        val h = handle ?: return
        try { engine.getSessionManager().remove(h) } catch (e: Exception) { Log.w(tag, "remove failed: ${e.message}") }
        handle = null
    }
}
