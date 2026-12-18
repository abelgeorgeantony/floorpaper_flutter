package com.abelgeorgeantony.floorpaper

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.PorterDuff
import java.io.File
import java.io.InputStream
import kotlin.math.min

/**
 * Pure-Kotlin GIF87a / GIF89a multi-frame decoder.
 *
 * Pre-composites every frame onto a full logical-screen ARGB_8888 bitmap,
 * supporting global & local color tables, transparency, interlacing, and all
 * four GIF89a disposal methods (0 = unspecified, 1 = keep, 2 = clear to
 * transparent, 3 = restore previous). Zero external dependencies, works from
 * API 21 upward.
 */
object GifFrameDecoder {

    data class Frame(
        val bitmap: Bitmap,
        val delayMs: Int,
    )

    data class DecodedGif(
        val width: Int,
        val height: Int,
        val frames: List<Frame>,
    )

    /** Matches browser / Android standard: 0ms or <=15ms frames clamp to 100ms. */
    const val DEFAULT_DELAY_MS = 100
    const val MIN_RAW_DELAY_MS = 16

    /** Safety cap (~48 MB of decoded ARGB_8888 frames) to prevent OOM on giant GIFs. */
    const val MAX_DECODED_BYTES = 48L * 1024L * 1024L

    fun isGif(file: File): Boolean {
        if (!file.isFile || file.length() < 6) return false
        return try {
            file.inputStream().use { stream ->
                val header = ByteArray(6)
                if (stream.read(header) != 6) return false
                val sig = String(header, Charsets.US_ASCII)
                sig == "GIF87a" || sig == "GIF89a"
            }
        } catch (_: Exception) {
            false
        }
    }

    fun decode(file: File): DecodedGif? {
        return try {
            file.inputStream().buffered().use { decode(it) }
        } catch (_: Exception) {
            null
        }
    }

    fun decode(stream: InputStream): DecodedGif? {
        val data = stream.readBytes()
        return Decoder(data).decode()
    }

    private class Decoder(private val data: ByteArray) {
        private var pos = 0

        private var logicalWidth = 0
        private var logicalHeight = 0
        private var gct: IntArray? = null

        // Graphic Control Extension state for the upcoming image descriptor.
        private var disposal = 0
        private var hasTransparency = false
        private var transparentIndex = -1
        private var delayMs = DEFAULT_DELAY_MS

        private fun readByte(): Int {
            if (pos >= data.size) return -1
            return data[pos++].toInt() and 0xFF
        }

        private fun readShort(): Int {
            val lo = readByte()
            val hi = readByte()
            if (lo < 0 || hi < 0) return -1
            return lo or (hi shl 8)
        }

        private fun readColorTable(count: Int): IntArray {
            val table = IntArray(count)
            for (i in 0 until count) {
                val r = readByte()
                val g = readByte()
                val b = readByte()
                if (r < 0 || g < 0 || b < 0) break
                table[i] = (0xFF shl 24) or (r shl 16) or (g shl 8) or b
            }
            return table
        }

        private fun skipSubBlocks() {
            while (true) {
                val size = readByte()
                if (size <= 0) break
                pos = min(data.size, pos + size)
            }
        }

        private fun readSubBlockStream(): ByteArray {
            val chunks = ArrayList<ByteArray>()
            var total = 0
            while (true) {
                val size = readByte()
                if (size <= 0) break
                val actual = min(size, data.size - pos)
                if (actual <= 0) break
                chunks.add(data.copyOfRange(pos, pos + actual))
                pos += actual
                total += actual
            }
            val out = ByteArray(total)
            var offset = 0
            for (chunk in chunks) {
                System.arraycopy(chunk, 0, out, offset, chunk.size)
                offset += chunk.size
            }
            return out
        }

        private fun resetGce() {
            disposal = 0
            hasTransparency = false
            transparentIndex = -1
            delayMs = DEFAULT_DELAY_MS
        }

        fun decode(): DecodedGif? {
            if (data.size < 13) return null
            val sig = String(data, 0, 6, Charsets.US_ASCII)
            if (sig != "GIF87a" && sig != "GIF89a") return null
            pos = 6

            logicalWidth = readShort()
            logicalHeight = readShort()
            if (logicalWidth <= 0 || logicalHeight <= 0) return null

            val packed = readByte()
            readByte() // bgColorIndex
            readByte() // pixelAspectRatio

            val hasGct = (packed and 0x80) != 0
            val gctSize = 1 shl ((packed and 0x07) + 1)
            if (hasGct) {
                gct = readColorTable(gctSize)
            }

            val frames = ArrayList<Frame>()
            val frameBytes = logicalWidth.toLong() * logicalHeight.toLong() * 4L
            var totalDecodedBytes = 0L
            // Persistent compositing canvas representing the current screen state.
            val canvasBitmap = Bitmap.createBitmap(
                logicalWidth,
                logicalHeight,
                Bitmap.Config.ARGB_8888,
            )
            val canvas = Canvas(canvasBitmap)
            canvas.drawColor(Color.TRANSPARENT, PorterDuff.Mode.CLEAR)

            var previousPixels: IntArray? = null
            val clearPaint = android.graphics.Paint().apply {
                color = Color.TRANSPARENT
                xfermode = android.graphics.PorterDuffXfermode(PorterDuff.Mode.CLEAR)
            }

            try {
                while (pos < data.size) {
                    val blockId = readByte()
                    when (blockId) {
                        0x3B, -1 -> break // Trailer or EOF
                        0x21 -> { // Extension
                            val label = readByte()
                            if (label == 0xF9) {
                                // Graphic Control Extension
                                val blockSize = readByte()
                                if (blockSize == 4) {
                                    val gcePacked = readByte()
                                    disposal = (gcePacked ushr 2) and 0x07
                                    hasTransparency = (gcePacked and 0x01) != 0
                                    val rawDelay = readShort() * 10
                                    delayMs = if (rawDelay < MIN_RAW_DELAY_MS) {
                                        DEFAULT_DELAY_MS
                                    } else {
                                        rawDelay
                                    }
                                    transparentIndex = readByte()
                                    readByte() // block terminator (0x00)
                                } else {
                                    pos = min(data.size, pos + maxOf(0, blockSize))
                                    skipSubBlocks()
                                }
                            } else {
                                skipSubBlocks()
                            }
                        }
                        0x2C -> { // Image Descriptor
                            val ix = readShort()
                            val iy = readShort()
                            val iw = readShort()
                            val ih = readShort()
                            val imgPacked = readByte()
                            if (iw <= 0 || ih <= 0 || imgPacked < 0) break

                            val hasLct = (imgPacked and 0x80) != 0
                            val interlaced = (imgPacked and 0x40) != 0
                            val lctSize = 1 shl ((imgPacked and 0x07) + 1)
                            val colorTable = if (hasLct) readColorTable(lctSize) else gct

                            val minCodeSize = readByte()
                            val compressed = readSubBlockStream()

                            if (colorTable != null && minCodeSize in 2..11) {
                                // Save state before drawing if disposal == 3 (restore previous).
                                if (disposal == 3) {
                                    if (previousPixels == null) {
                                        previousPixels = IntArray(logicalWidth * logicalHeight)
                                    }
                                    canvasBitmap.getPixels(
                                        previousPixels,
                                        0,
                                        logicalWidth,
                                        0,
                                        0,
                                        logicalWidth,
                                        logicalHeight,
                                    )
                                }

                                val indices = decodeLzw(compressed, minCodeSize, iw * ih)
                                val framePixels = IntArray(iw * ih)
                                val effectiveTransparent = if (hasTransparency) transparentIndex else -1

                                if (!interlaced) {
                                    for (i in framePixels.indices) {
                                        val idx = indices[i].toInt() and 0xFF
                                        framePixels[i] = if (idx == effectiveTransparent || idx >= colorTable.size) {
                                            Color.TRANSPARENT
                                        } else {
                                            colorTable[idx]
                                        }
                                    }
                                } else {
                                    val passStarts = intArrayOf(0, 4, 2, 1)
                                    val passSteps = intArrayOf(8, 8, 4, 2)
                                    var srcRow = 0
                                    for (pass in 0 until 4) {
                                        var dstRow = passStarts[pass]
                                        while (dstRow < ih && srcRow < ih) {
                                            val srcOff = srcRow * iw
                                            val dstOff = dstRow * iw
                                            for (x in 0 until iw) {
                                                val idx = indices[srcOff + x].toInt() and 0xFF
                                                framePixels[dstOff + x] =
                                                    if (idx == effectiveTransparent || idx >= colorTable.size) {
                                                        Color.TRANSPARENT
                                                    } else {
                                                        colorTable[idx]
                                                    }
                                            }
                                            srcRow++
                                            dstRow += passSteps[pass]
                                        }
                                    }
                                }

                                val patch = Bitmap.createBitmap(
                                    framePixels,
                                    iw,
                                    ih,
                                    Bitmap.Config.ARGB_8888,
                                )
                                canvas.drawBitmap(patch, ix.toFloat(), iy.toFloat(), null)
                                patch.recycle()

                                val snapshot = canvasBitmap.copy(Bitmap.Config.ARGB_8888, false)
                                frames.add(Frame(snapshot, delayMs))
                                totalDecodedBytes += frameBytes
                                if (totalDecodedBytes + frameBytes > MAX_DECODED_BYTES) {
                                    break
                                }

                                // Apply disposal method after capturing the rendered frame.
                                when (disposal) {
                                    2 -> {
                                        canvas.drawRect(
                                            ix.toFloat(),
                                            iy.toFloat(),
                                            (ix + iw).toFloat(),
                                            (iy + ih).toFloat(),
                                            clearPaint,
                                        )
                                    }
                                    3 -> {
                                        if (previousPixels != null) {
                                            canvasBitmap.setPixels(
                                                previousPixels,
                                                0,
                                                logicalWidth,
                                                0,
                                                0,
                                                logicalWidth,
                                                logicalHeight,
                                            )
                                        }
                                    }
                                }
                            }
                            resetGce()
                        }
                        0x00 -> continue
                        else -> break
                    }
                }
            } finally {
                canvasBitmap.recycle()
            }

            return if (frames.isEmpty()) null else DecodedGif(logicalWidth, logicalHeight, frames)
        }

        private fun decodeLzw(compressed: ByteArray, minCodeSize: Int, pixelCount: Int): ByteArray {
            val out = ByteArray(pixelCount)
            val clearCode = 1 shl minCodeSize
            val eoiCode = clearCode + 1

            val maxStack = 4096
            val prefix = IntArray(maxStack)
            val suffix = ByteArray(maxStack)
            val pixelStack = ByteArray(maxStack + 1)

            var codeSize = minCodeSize + 1
            var codeMask = (1 shl codeSize) - 1
            var available = clearCode + 2

            for (code in 0 until clearCode) {
                prefix[code] = 0
                suffix[code] = code.toByte()
            }

            var datum = 0
            var bits = 0
            var bytePos = 0
            var outPos = 0
            var oldCode = -1
            var first = 0
            var top = 0

            while (outPos < pixelCount) {
                if (top == 0) {
                    while (bits < codeSize) {
                        if (bytePos >= compressed.size) return out
                        datum = datum or ((compressed[bytePos++].toInt() and 0xFF) shl bits)
                        bits += 8
                    }
                    var code = datum and codeMask
                    datum = datum ushr codeSize
                    bits -= codeSize

                    if (code == eoiCode) break
                    if (code == clearCode) {
                        codeSize = minCodeSize + 1
                        codeMask = (1 shl codeSize) - 1
                        available = clearCode + 2
                        oldCode = -1
                        continue
                    }
                    if (oldCode == -1) {
                        if (code >= clearCode) break
                        pixelStack[top++] = suffix[code]
                        oldCode = code
                        first = code
                        continue
                    }

                    val inCode = code
                    if (code >= available) {
                        pixelStack[top++] = first.toByte()
                        code = oldCode
                    }
                    while (code >= clearCode) {
                        if (top >= maxStack) break
                        pixelStack[top++] = suffix[code]
                        code = prefix[code]
                    }
                    first = suffix[code].toInt() and 0xFF
                    if (top < maxStack) {
                        pixelStack[top++] = first.toByte()
                    }

                    if (available < maxStack) {
                        prefix[available] = oldCode
                        suffix[available] = first.toByte()
                        available++
                        if ((available and codeMask) == 0 && available < maxStack) {
                            codeSize++
                            codeMask += available
                        }
                    }
                    oldCode = inCode
                }

                top--
                out[outPos++] = pixelStack[top]
            }

            return out
        }
    }
}
