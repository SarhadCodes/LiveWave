package com.livewave.kurdlogs.live_wave.playback

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.zip.GZIPInputStream
import java.util.zip.Inflater

/**
 * Experimental DLHD segment unwrap (browser LiveLoader equivalent).
 * Removable with the DLHD OkHttp interceptor — does not affect normal IPTV.
 *
 * Segments may be PNG/WebP containers carrying MPEG-TS (sync 0x47).
 */
internal object DlhdTsUnwrap {
    private val TSGZ = byteArrayOf(84, 73, 75, 84, 73, 75, 84, 83, 71, 90) // TIKTIKTSGZ
    private val TRAW = byteArrayOf(84, 73, 75, 84, 73, 75, 82, 65, 87) // TIKTIKRAW
    private val TPIX = byteArrayOf(84, 73, 75, 84, 73, 75, 80, 88) // TIKTIKPX

    fun maybeUnwrap(bytes: ByteArray): ByteArray {
        if (bytes.isEmpty()) return bytes
        // Already looks like MPEG-TS
        if (bytes.size >= 188 && bytes[0] == 0x47.toByte() && bytes[188] == 0x47.toByte()) {
            return bytes
        }

        webpExifTs(bytes)?.let { return it }
        pngIendTs(bytes)?.let { return it }

        val isPng = bytes.size >= 8 && bytes[0] == 0x89.toByte() && bytes[1] == 0x50.toByte()
        if (isPng) {
            unwrapPixels(bytes)?.let { return it }
        }

        indexOf(bytes, TRAW)?.let { idx ->
            val ts = bytes.copyOfRange(idx + TRAW.size, bytes.size)
            if (ts.isNotEmpty() && ts[0] == 0x47.toByte()) return ts
        }
        indexOf(bytes, TSGZ)?.let { idx ->
            return gunzip(bytes.copyOfRange(idx + TSGZ.size, bytes.size))
        }

        // Last resort: scan for TS sync pairs
        var i = 0
        val limit = (bytes.size - 188).coerceAtMost(64 * 1024)
        while (i < limit) {
            if (bytes[i] == 0x47.toByte() && bytes[i + 188] == 0x47.toByte()) {
                return bytes.copyOfRange(i, bytes.size)
            }
            i++
        }
        return bytes
    }

    private fun webpExifTs(bytes: ByteArray): ByteArray? {
        if (bytes.size < 16) return null
        if (!asciiEquals(bytes, 0, "RIFF") || !asciiEquals(bytes, 8, "WEBP")) return null
        val dv = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        var off = 12
        while (off + 8 <= bytes.size) {
            val tag = String(bytes, off, 4, Charsets.US_ASCII)
            val n = dv.getInt(off + 4)
            off += 8
            if (n < 0 || off + n > bytes.size) return null
            if (tag == "EXIF") {
                val data = bytes.copyOfRange(off, off + n)
                if (data.size >= 188 && data[0] == 0x47.toByte() && data[188] == 0x47.toByte()) {
                    return data
                }
                return null
            }
            off += n + (n and 1)
        }
        return null
    }

    private fun pngIendTs(bytes: ByteArray): ByteArray? {
        if (bytes.size < 16 || bytes[0] != 0x89.toByte() || bytes[1] != 0x50.toByte()) return null
        val dv = ByteBuffer.wrap(bytes).order(ByteOrder.BIG_ENDIAN)
        var off = 8
        while (off + 8 <= bytes.size) {
            val len = dv.getInt(off)
            if (len > bytes.size - off - 12) return null
            val type = String(bytes, off + 4, 4, Charsets.US_ASCII)
            off += 8 + len + 4
            if (type == "IEND") {
                if (off < bytes.size &&
                    bytes[off] == 0x47.toByte() &&
                    off + 188 < bytes.size &&
                    bytes[off + 188] == 0x47.toByte()
                ) {
                    return bytes.copyOfRange(off, bytes.size)
                }
                return null
            }
        }
        return null
    }

    private fun unwrapPixels(bytes: ByteArray): ByteArray? {
        // Prefer native Bitmap decode (much faster than manual PNG filters).
        extractTsFromRgb(pngRgbViaBitmap(bytes))?.let { return it }
        return extractTsFromRgb(pngRgb(bytes))
    }

    private fun extractTsFromRgb(rgb: ByteArray?): ByteArray? {
        if (rgb == null || rgb.size < 12) return null
        for (k in 0 until 8) {
            if (rgb[k] != TPIX[k]) return null
        }
        val n = ByteBuffer.wrap(rgb, 8, 4).order(ByteOrder.BIG_ENDIAN).int
        if (n <= 0 || 12 + n > rgb.size) return null
        val gz = rgb.copyOfRange(12, 12 + n)
        if (gz.size < 2 || gz[0] != 0x1f.toByte() || gz[1] != 0x8b.toByte()) return null
        val ts = gunzip(gz)
        if (ts.isEmpty() || ts[0] != 0x47.toByte()) return null
        return ts
    }

    private fun pngRgbViaBitmap(png: ByteArray): ByteArray? {
        return try {
            val opts = android.graphics.BitmapFactory.Options().apply {
                inPreferredConfig = android.graphics.Bitmap.Config.ARGB_8888
                inScaled = false
            }
            val bmp = android.graphics.BitmapFactory.decodeByteArray(png, 0, png.size, opts)
                ?: return null
            try {
                val w = bmp.width
                val h = bmp.height
                if (w <= 0 || h <= 0) return null
                val pixels = IntArray(w * h)
                bmp.getPixels(pixels, 0, w, 0, 0, w, h)
                val rgb = ByteArray(w * h * 3)
                var dst = 0
                for (p in pixels) {
                    rgb[dst++] = ((p ushr 16) and 0xff).toByte()
                    rgb[dst++] = ((p ushr 8) and 0xff).toByte()
                    rgb[dst++] = (p and 0xff).toByte()
                }
                rgb
            } finally {
                bmp.recycle()
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun pngRgb(png: ByteArray): ByteArray? {
        if (png.size < 8 || png[0] != 0x89.toByte() || png[1] != 0x50.toByte()) return null
        val dv = ByteBuffer.wrap(png).order(ByteOrder.BIG_ENDIAN)
        var off = 8
        var w = 0
        var h = 0
        var depth = 0
        var ctype = 0
        var interlace = 0
        val idats = ArrayList<ByteArray>()
        while (off + 8 <= png.size) {
            val len = dv.getInt(off)
            if (len > png.size - off - 12) return null
            val type = String(png, off + 4, 4, Charsets.US_ASCII)
            val data = png.copyOfRange(off + 8, off + 8 + len)
            when (type) {
                "IHDR" -> {
                    val hd = ByteBuffer.wrap(data).order(ByteOrder.BIG_ENDIAN)
                    w = hd.int
                    h = hd.int
                    depth = data[8].toInt() and 0xff
                    ctype = data[9].toInt() and 0xff
                    interlace = data[12].toInt() and 0xff
                }
                "IDAT" -> idats.add(data)
                "IEND" -> {
                    off = png.size
                }
            }
            off += 12 + len
        }
        if (w <= 0 || h <= 0 || depth != 8 || interlace != 0 || (ctype != 2 && ctype != 6)) {
            return null
        }
        var zlen = 0
        for (p in idats) zlen += p.size
        val zbuf = ByteArray(zlen)
        var zoff = 0
        for (p in idats) {
            System.arraycopy(p, 0, zbuf, zoff, p.size)
            zoff += p.size
        }
        val raw = inflateZlib(zbuf) ?: return null
        val bpp = if (ctype == 6) 4 else 3
        val stride = w * bpp
        val rgb = ByteArray(w * h * 3)
        var src = 0
        var dst = 0
        var prev = ByteArray(stride)
        for (y in 0 until h) {
            if (src + 1 + stride > raw.size) return null
            val filter = raw[src].toInt() and 0xff
            src++
            val row = raw.copyOfRange(src, src + stride)
            src += stride
            val recon = ByteArray(stride)
            for (i in 0 until stride) {
                val a = if (i >= bpp) recon[i - bpp].toInt() and 0xff else 0
                val b = prev[i].toInt() and 0xff
                val c = if (i >= bpp) prev[i - bpp].toInt() and 0xff else 0
                var v = row[i].toInt() and 0xff
                v = when (filter) {
                    1 -> (v + a) and 0xff
                    2 -> (v + b) and 0xff
                    3 -> (v + ((a + b) shr 1)) and 0xff
                    4 -> (v + paeth(a, b, c)) and 0xff
                    0 -> v
                    else -> return null
                }
                recon[i] = v.toByte()
            }
            if (ctype == 2) {
                System.arraycopy(recon, 0, rgb, dst, stride)
                dst += stride
            } else {
                var i = 0
                while (i < stride) {
                    rgb[dst++] = recon[i]
                    rgb[dst++] = recon[i + 1]
                    rgb[dst++] = recon[i + 2]
                    i += 4
                }
            }
            prev = recon
        }
        return rgb
    }

    private fun paeth(a: Int, b: Int, c: Int): Int {
        val p = a + b - c
        val pa = kotlin.math.abs(p - a)
        val pb = kotlin.math.abs(p - b)
        val pc = kotlin.math.abs(p - c)
        return when {
            pa <= pb && pa <= pc -> a
            pb <= pc -> b
            else -> c
        }
    }

    private fun inflateZlib(buf: ByteArray): ByteArray? {
        return try {
            val inflater = Inflater()
            inflater.setInput(buf)
            val out = ByteArrayOutputStream(buf.size * 2)
            val tmp = ByteArray(16 * 1024)
            while (!inflater.finished()) {
                val n = inflater.inflate(tmp)
                if (n == 0 && inflater.needsInput()) break
                out.write(tmp, 0, n)
            }
            inflater.end()
            out.toByteArray()
        } catch (_: Exception) {
            null
        }
    }

    private fun gunzip(gz: ByteArray): ByteArray {
        GZIPInputStream(ByteArrayInputStream(gz)).use { input ->
            return input.readBytes()
        }
    }

    private fun indexOf(hay: ByteArray, needle: ByteArray): Int? {
        if (needle.isEmpty() || hay.size < needle.size) return null
        outer@ for (i in 0..(hay.size - needle.size)) {
            for (j in needle.indices) {
                if (hay[i + j] != needle[j]) continue@outer
            }
            return i
        }
        return null
    }

    private fun asciiEquals(bytes: ByteArray, offset: Int, expected: String): Boolean {
        if (offset + expected.length > bytes.size) return false
        for (i in expected.indices) {
            if (bytes[offset + i].toInt().toChar() != expected[i]) return false
        }
        return true
    }
}
