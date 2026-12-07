package com.pokepad.remote.video

import com.pokepad.remote.protocol.VideoChunkHeader
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class FrameReassemblerTest {

    @Test
    fun xorFec_recoversSingleMissingChunk() {
        var completed: ByteArray? = null
        val reassembler = FrameReassembler(
            onFrameComplete = { _, data, _ -> completed = data },
            onKeyframeNeeded = {}
        )

        val c0 = byteArrayOf(1, 2, 3, 4)
        val c1 = byteArrayOf(5, 6, 7, 8)
        val parity = ByteArray(4) { i -> (c0[i].toInt() xor c1[i].toInt()).toByte() }

        reassembler.onChunk(VideoChunkHeader(10, 0, 2, 1, 1280, 720), c0)
        // Drop c1, recover via parity
        assertTrue(reassembler.tryXorFecRecover(10, parity))
        assertArrayEquals(c0 + c1, completed)
    }
}
