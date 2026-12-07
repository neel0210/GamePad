package com.pokepad.remote.video

import android.media.MediaCodec
import android.media.MediaFormat
import android.os.Build
import android.view.Surface
import java.nio.ByteBuffer

/**
 * Hardware H.264 decoder outputting zero-copy directly to a SurfaceView's Surface.
 */
class LowLatencyVideoDecoder {
    private var codec: MediaCodec? = null
    private val bufferInfo = MediaCodec.BufferInfo()
    private var isStarted = false

    @Synchronized
    fun start(surface: Surface, width: Int = 1280, height: Int = 720, mimeType: String = MediaFormat.MIMETYPE_VIDEO_AVC) {
        stop()
        val format = MediaFormat.createVideoFormat(mimeType, width, height).apply {
            setInteger(MediaFormat.KEY_PRIORITY, 0) // Realtime priority
            setInteger(MediaFormat.KEY_OPERATING_RATE, 60)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
            }
        }
        val decoder = MediaCodec.createDecoderByType(mimeType)
        decoder.configure(format, surface, null, 0)
        decoder.start()
        codec = decoder
        isStarted = true
    }

    @Synchronized
    fun decodeFrame(annexB: ByteArray, ptsUs: Long, isKeyframe: Boolean) {
        val decoder = codec ?: return
        if (!isStarted) return

        val inIdx = runCatching { decoder.dequeueInputBuffer(0L) }.getOrDefault(-1)
        if (inIdx >= 0) {
            val inputBuf: ByteBuffer? = decoder.getInputBuffer(inIdx)
            inputBuf?.clear()
            inputBuf?.put(annexB)
            val flags = if (isKeyframe) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0
            decoder.queueInputBuffer(inIdx, 0, annexB.size, ptsUs, flags)
        }

        // Drain all available output frames immediately, rendering only the latest to avoid queue buildup
        var outIdx = decoder.dequeueOutputBuffer(bufferInfo, 0L)
        while (outIdx >= 0) {
            val nextIdx = decoder.dequeueOutputBuffer(bufferInfo, 0L)
            val hasNewerFrame = nextIdx >= 0
            // Drop stale frame if a newer one is already decoded
            decoder.releaseOutputBuffer(outIdx, !hasNewerFrame)
            outIdx = nextIdx
        }
    }

    @Synchronized
    fun stop() {
        isStarted = false
        runCatching {
            codec?.stop()
            codec?.release()
        }
        codec = null
    }
}
