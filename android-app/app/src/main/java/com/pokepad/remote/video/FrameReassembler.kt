package com.pokepad.remote.video

import com.pokepad.remote.protocol.VideoChunkHeader

/**
 * Reassembles fragmented H.264/HEVC video frames with:
 * - Stale-frame drop (discards older frames once a newer frameId arrives)
 * - Single-packet XOR FEC recovery when a parity chunk is supplied
 * - Fast keyframe recovery request callback on unrecoverable gaps
 */
class FrameReassembler(
    private val onFrameComplete: (frameId: Int, data: ByteArray, isKeyframe: Boolean) -> Unit,
    private val onKeyframeNeeded: (lastGoodFrameId: Int) -> Unit
) {
    private var activeFrameId = -1
    private var lastCompletedFrameId = 0
    private var expectedChunks = 0
    private var receivedMask = 0L
    private var isKeyframe = false
    private val chunks = arrayOfNulls<ByteArray>(64)

    fun onChunk(header: VideoChunkHeader, payload: ByteArray) {
        if (header.frameId < activeFrameId || header.chunkCount <= 0 || header.chunkCount > 64) {
            return
        }
        if (header.frameId > activeFrameId) {
            if (activeFrameId >= 0 && receivedMask != ((1L shl expectedChunks) - 1L)) {
                // Previous frame was incomplete; request keyframe recovery if gap
                onKeyframeNeeded(lastCompletedFrameId)
            }
            resetForFrame(header.frameId, header.chunkCount, (header.codecFlags.toInt() and 0x01) != 0)
        }
        if (header.chunkIndex in 0 until expectedChunks) {
            chunks[header.chunkIndex] = payload
            receivedMask = receivedMask or (1L shl header.chunkIndex)
            if (receivedMask == ((1L shl expectedChunks) - 1L)) {
                emitCompleteFrame()
            }
        }
    }

    /**
     * Recovers a single missing chunk using XOR parity if exactly 1 chunk is missing.
     */
    fun tryXorFecRecover(frameId: Int, parityPayload: ByteArray): Boolean {
        if (frameId != activeFrameId || expectedChunks <= 1) return false
        val fullMask = (1L shl expectedChunks) - 1L
        val missingMask = fullMask and receivedMask.inv()
        if (missingMask == 0L || (missingMask and (missingMask - 1L)) != 0L) {
            return false // 0 or >1 chunks missing
        }
        val missingIdx = java.lang.Long.numberOfTrailingZeros(missingMask)
        val recovered = parityPayload.copyOf()
        for (i in 0 until expectedChunks) {
            if (i == missingIdx) continue
            val c = chunks[i] ?: return false
            for (b in c.indices) {
                if (b < recovered.size) {
                    recovered[b] = (recovered[b].toInt() xor c[b].toInt()).toByte()
                }
            }
        }
        chunks[missingIdx] = recovered
        receivedMask = fullMask
        emitCompleteFrame()
        return true
    }

    private fun resetForFrame(frameId: Int, chunkCount: Int, keyframe: Boolean) {
        for (i in 0 until expectedChunks) chunks[i] = null
        activeFrameId = frameId
        expectedChunks = chunkCount
        receivedMask = 0L
        isKeyframe = keyframe
    }

    private fun emitCompleteFrame() {
        var totalSize = 0
        for (i in 0 until expectedChunks) {
            totalSize += chunks[i]?.size ?: 0
        }
        val out = ByteArray(totalSize)
        var offset = 0
        for (i in 0 until expectedChunks) {
            val c = chunks[i] ?: continue
            System.arraycopy(c, 0, out, offset, c.size)
            offset += c.size
            chunks[i] = null
        }
        lastCompletedFrameId = activeFrameId
        expectedChunks = 0
        receivedMask = 0L
        onFrameComplete(lastCompletedFrameId, out, isKeyframe)
    }
}
