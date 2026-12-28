package com.gamepad.remote.net

import com.gamepad.remote.protocol.ProtocolConstants
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.fail
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream

class TcpFrameFramingTest {

    private fun frameOf(size: Int): ByteArray = ByteArray(size) { (it % 251).toByte() }

    @Test
    fun roundTrip_writesFourByteBigEndianLengthPrefix() {
        val frame = frameOf(ProtocolConstants.HEADER_SIZE + 16) // header + AEAD tag, e.g. DISCONNECT
        val sink = ByteArrayOutputStream()
        TcpFrameFraming.writeFrame(DataOutputStream(sink), frame)

        val wire = sink.toByteArray()
        assertEquals(4 + frame.size, wire.size)
        // 40 = 0x00000028 big-endian; a 2-byte prefix would read 0x0028 here.
        assertArrayEquals(byteArrayOf(0, 0, 0, 40), wire.copyOfRange(0, 4))

        val decoded = TcpFrameFraming.readFrame(DataInputStream(ByteArrayInputStream(wire)))
        assertArrayEquals(frame, decoded)
    }

    @Test
    fun roundTrip_backToBackFramesAndMaxSize() {
        val small = frameOf(ProtocolConstants.HEADER_SIZE)
        val max = frameOf(TcpFrameFraming.MAX_FRAME_BYTES)
        val sink = ByteArrayOutputStream()
        val out = DataOutputStream(sink)
        TcpFrameFraming.writeFrame(out, small)
        TcpFrameFraming.writeFrame(out, max)

        val inp = DataInputStream(ByteArrayInputStream(sink.toByteArray()))
        assertArrayEquals(small, TcpFrameFraming.readFrame(inp))
        assertArrayEquals(max, TcpFrameFraming.readFrame(inp))
    }

    @Test
    fun read_rejectsOversizedLengthWithoutReadingBody() {
        // Length prefix claims MAX+1; no body follows. Must fail on the
        // prefix itself (IllegalArgumentException), not block/EOF on body.
        val sink = ByteArrayOutputStream()
        DataOutputStream(sink).writeInt(TcpFrameFraming.MAX_FRAME_BYTES + 1)
        try {
            TcpFrameFraming.readFrame(DataInputStream(ByteArrayInputStream(sink.toByteArray())))
            fail("oversized frame length must be rejected")
        } catch (expected: IllegalArgumentException) {
            // expected
        }
    }

    @Test
    fun read_rejectsUndersizedAndNegativeLengths() {
        for (badLen in listOf(0, ProtocolConstants.HEADER_SIZE - 1, -1, Int.MIN_VALUE)) {
            val sink = ByteArrayOutputStream()
            DataOutputStream(sink).writeInt(badLen)
            try {
                TcpFrameFraming.readFrame(DataInputStream(ByteArrayInputStream(sink.toByteArray())))
                fail("frame length $badLen must be rejected")
            } catch (expected: IllegalArgumentException) {
                // expected
            }
        }
    }

    @Test
    fun write_rejectsOversizedAndUndersizedFrames() {
        for (badSize in listOf(0, ProtocolConstants.HEADER_SIZE - 1, TcpFrameFraming.MAX_FRAME_BYTES + 1)) {
            try {
                TcpFrameFraming.writeFrame(DataOutputStream(ByteArrayOutputStream()), frameOf(badSize))
                fail("frame size $badSize must be rejected")
            } catch (expected: IllegalArgumentException) {
                // expected
            }
        }
    }
}
