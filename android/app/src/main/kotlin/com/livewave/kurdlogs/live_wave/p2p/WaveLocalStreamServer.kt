package com.livewave.kurdlogs.live_wave.p2p

import android.util.Log
import java.io.BufferedReader
import java.io.File
import java.io.IOException
import java.io.InputStreamReader
import java.io.OutputStream
import java.io.RandomAccessFile
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/**
 * Loopback-only HTTP bridge for ONE selected torrent file.
 *
 * Data path: a piece is served only after TorrentHandle.havePiece(piece) is true
 * (libtorrent marks a piece as had only after its hash is verified). Bytes are then
 * read from the torrent's on-disk file in 64 KiB chunks. No native alert buffers
 * (ReadPieceAlert.bufferPtr) are touched, so there is no native-lifetime hazard.
 *
 * Assumption still to be proven by the integrity test: bytes of a "had" piece are
 * visible to a normal file read.
 */
class WaveLocalStreamServer(private val manager: WaveTorrentManager) {
    private val tag = "WaveLocalStreamServer"

    private var serverSocket: ServerSocket? = null
    private var acceptThread: Thread? = null
    @Volatile private var running = false

    private val pool = ThreadPoolExecutor(
        2, 8, 30, TimeUnit.SECONDS, ArrayBlockingQueue(16),
    )

    @Volatile private var file: WaveTorrentFile? = null
    @Volatile private var infoHash: String? = null
    private val activeRequests = AtomicInteger(0)

    val port: Int get() = serverSocket?.localPort ?: -1

    /** Binds 127.0.0.1 on an ephemeral port. Call from a background thread. */
    fun start() {
        if (running) return
        val ss = ServerSocket(0, 16, InetAddress.getByName("127.0.0.1"))
        serverSocket = ss
        running = true
        acceptThread = Thread({
            while (running) {
                try {
                    val s = ss.accept()
                    s.soTimeout = READ_TIMEOUT_MS
                    try { pool.execute { handle(s) } } catch (e: RejectedExecutionException) { s.close() }
                } catch (e: IOException) {
                    if (running) Log.w(tag, "accept failed: ${e.message}")
                }
            }
        }, "wave-stream-accept").also { it.isDaemon = true; it.start() }
        Log.i(tag, "listening on 127.0.0.1:${ss.localPort}")
    }

    /** Selects the single file this server may serve and returns its URL. */
    fun serve(infoHash: String, file: WaveTorrentFile): String {
        this.infoHash = infoHash.lowercase()
        this.file = file
        return "http://127.0.0.1:$port/stream/${this.infoHash}/${file.index}"
    }

    fun stop() {
        running = false
        try { serverSocket?.close() } catch (_: IOException) {}
        pool.shutdownNow()
    }

    // ---------------------------------------------------------------- request handling

    private fun handle(socket: Socket) {
        socket.use { s ->
            try {
                val reader = BufferedReader(InputStreamReader(s.getInputStream(), Charsets.ISO_8859_1))
                val requestLine = reader.readLine() ?: return
                var rangeHeader: String? = null
                var headerCount = 0
                while (true) {
                    val line = reader.readLine() ?: break
                    if (line.isEmpty()) break
                    if (++headerCount > 64) { reply(s.getOutputStream(), 431, "Too many headers"); return }
                    if (line.startsWith("Range:", ignoreCase = true)) rangeHeader = line.substring(6).trim()
                }
                respond(s, requestLine, rangeHeader)
            } catch (e: IOException) {
                // client went away or timed out
            } catch (e: Exception) {
                Log.e(tag, "request failed", e)
            }
        }
    }

    private fun respond(s: Socket, requestLine: String, rangeHeader: String?) {
        val out = s.getOutputStream()
        val parts = requestLine.split(" ")
        if (parts.size != 3) { reply(out, 400, "Bad request"); return }
        val method = parts[0]
        if (method != "GET" && method != "HEAD") { reply(out, 405, "Method not allowed", "Allow: GET, HEAD"); return }

        val f = file
        val hash = infoHash
        val m = PATH.matchEntire(parts[1].substringBefore('?'))
        if (f == null || hash == null || m == null ||
            m.groupValues[1].lowercase() != hash || m.groupValues[2].toIntOrNull() != f.index
        ) { reply(out, 404, "Not found"); return }

        val size = f.size
        var start = 0L
        var end = size - 1
        var partial = false
        if (rangeHeader != null) {
            when (val r = parseRange(rangeHeader, size)) {
                is RangeResult.Unsatisfiable -> { reply(out, 416, "Range not satisfiable", "Content-Range: bytes */$size"); return }
                is RangeResult.Ok -> { start = r.start; end = r.end; partial = true }
                RangeResult.Ignore -> {}
            }
        }
        val length = end - start + 1
        val head = StringBuilder()
            .append(if (partial) "HTTP/1.1 206 Partial Content\r\n" else "HTTP/1.1 200 OK\r\n")
            .append("Content-Type: ").append(mime(f.path)).append("\r\n")
            .append("Accept-Ranges: bytes\r\n")
            .append("Content-Length: ").append(length).append("\r\n")
        if (partial) head.append("Content-Range: bytes $start-$end/$size\r\n")
        head.append("Connection: close\r\n\r\n")
        out.write(head.toString().toByteArray(Charsets.ISO_8859_1))
        out.flush()
        if (method == "HEAD" || length <= 0) return

        activeRequests.incrementAndGet()
        try {
            stream(s, out, f, start, end)
        } finally {
            if (activeRequests.decrementAndGet() == 0) {
                try { manager.handle?.clearPieceDeadlines() } catch (_: Exception) {}
            }
        }
    }

    // ---------------------------------------------------------------- streaming

    private fun stream(s: Socket, out: OutputStream, f: WaveTorrentFile, start: Long, end: Long) {
        val pieceLen = manager.pieceLength().toLong()
        val saveDir = manager.saveDir ?: throw IOException("No save dir")
        val target = File(saveDir, f.path).canonicalFile
        // Strict containment: never serve anything outside the torrent's save directory.
        if (!target.path.startsWith(saveDir.canonicalPath + File.separator)) throw IOException("Path escape blocked")

        var pos = start
        val buf = ByteArray(CHUNK)
        var raf: RandomAccessFile? = null
        try {
            while (pos <= end && running && !s.isClosed) {
                val global = f.torrentOffset + pos
                val piece = (global / pieceLen).toInt()
                if (!awaitPiece(s, piece, pieceLen, f, pos)) return
                // Largest span we can read without leaving this verified piece, the file, or the range.
                val pieceEndGlobal = (piece + 1L) * pieceLen
                val n = minOf(CHUNK.toLong(), pieceEndGlobal - global, end - pos + 1).toInt()
                if (raf == null) raf = RandomAccessFile(target, "r")
                raf.seek(pos)
                raf.readFully(buf, 0, n)
                out.write(buf, 0, n)
                pos += n
            }
            out.flush()
        } finally {
            try { raf?.close() } catch (_: IOException) {}
        }
    }

    /** Blocks (polling, no alert-thread involvement) until [piece] is verified, or the client/timeout ends it. */
    private fun awaitPiece(s: Socket, piece: Int, pieceLen: Long, f: WaveTorrentFile, pos: Long): Boolean {
        if (manager.havePiece(piece)) return true
        val lastPiece = ((f.torrentOffset + f.size - 1) / pieceLen).toInt()
        // Prioritise a small window around the requested position; earlier pieces get earlier deadlines.
        for (i in 0 until WINDOW) {
            val p = piece + i
            if (p > lastPiece) break
            if (!manager.havePiece(p)) manager.requestPiece(p, 500 + i * 400)
        }
        var waited = 0L
        while (running && !s.isClosed) {
            if (manager.havePiece(piece)) return true
            if (waited >= PIECE_TIMEOUT_MS) { Log.w(tag, "timeout waiting for piece $piece"); return false }
            Thread.sleep(100)
            waited += 100
            if (waited % 1000L == 0L) probeClient(s)
        }
        return false
    }

    /** Detects a disconnected client while we are blocked waiting for data. */
    private fun probeClient(s: Socket) {
        try { s.sendUrgentData(0) } catch (e: IOException) { try { s.close() } catch (_: IOException) {} }
    }

    // ---------------------------------------------------------------- helpers

    private sealed class RangeResult {
        data class Ok(val start: Long, val end: Long) : RangeResult()
        object Unsatisfiable : RangeResult()
        object Ignore : RangeResult()
    }

    private fun parseRange(header: String, size: Long): RangeResult {
        val m = Regex("^bytes=(\\d*)-(\\d*)$").matchEntire(header.trim()) ?: return RangeResult.Ignore
        val a = m.groupValues[1]
        val b = m.groupValues[2]
        if (a.isEmpty() && b.isEmpty()) return RangeResult.Ignore
        return try {
            if (a.isEmpty()) {
                val suffix = b.toLong()
                if (suffix == 0L) RangeResult.Unsatisfiable
                else RangeResult.Ok(maxOf(0L, size - suffix), size - 1)
            } else {
                val s = a.toLong()
                val e = if (b.isEmpty()) size - 1 else minOf(b.toLong(), size - 1)
                if (s >= size || (b.isNotEmpty() && b.toLong() < s)) RangeResult.Unsatisfiable
                else RangeResult.Ok(s, e)
            }
        } catch (e: NumberFormatException) {
            RangeResult.Unsatisfiable
        }
    }

    private fun reply(out: OutputStream, code: Int, text: String, extra: String? = null) {
        val sb = StringBuilder("HTTP/1.1 $code $text\r\nContent-Length: 0\r\nConnection: close\r\n")
        if (extra != null) sb.append(extra).append("\r\n")
        sb.append("\r\n")
        out.write(sb.toString().toByteArray(Charsets.ISO_8859_1))
        out.flush()
    }

    private fun mime(path: String): String = when (path.substringAfterLast('.', "").lowercase()) {
        "mp4", "m4v" -> "video/mp4"
        "mkv" -> "video/x-matroska"
        "webm" -> "video/webm"
        "avi" -> "video/x-msvideo"
        "ts" -> "video/mp2t"
        "mov" -> "video/quicktime"
        "ogv" -> "video/ogg"
        else -> "application/octet-stream"
    }

    companion object {
        private val PATH = Regex("^/stream/([0-9a-fA-F]{40})/(\\d+)$")
        private const val CHUNK = 64 * 1024
        private const val WINDOW = 8
        private const val PIECE_TIMEOUT_MS = 60_000L
        private const val READ_TIMEOUT_MS = 15_000
    }
}
