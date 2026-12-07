package com.pokepad.remote.protocol

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Test
import java.nio.ByteBuffer

class ProtocolTest {

    @Test
    fun headerAndGamepadState_matchesSpecExample1() {
        val header = PacketHeader(
            channel = Channel.INPUT,
            msgType = InputMsg.GAMEPAD_STATE,
            flags = 0,
            sequence = 42L,
            timestampUs = 100_000_000L,
            payloadLen = GamepadState.SIZE
        )
        val state = GamepadState(buttons = ButtonMask.A or ButtonMask.DPAD_RIGHT)

        val buf = ByteBuffer.allocate(ProtocolConstants.HEADER_SIZE + GamepadState.SIZE)
        header.writeTo(buf)
        state.writeTo(buf)
        buf.flip()

        val expected = byteArrayOf(
            0x50, 0x4B, 0x01, 0x02, 0x01, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x2A,
            0x00, 0x00, 0x00, 0x00, 0x05, 0xF5.toByte(), 0xE1.toByte(), 0x00,
            0x00, 0x10,
            0x00, 0x00, 0x40, 0x01,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00,
            0x00, 0x00
        )
        assertArrayEquals(expected, buf.array())

        val decodedHeader = PacketHeader.readFrom(buf)
        val decodedState = GamepadState.readFrom(buf)
        assertEquals(header, decodedHeader)
        assertEquals(state, decodedState)
    }

    @Test(expected = IllegalArgumentException::class)
    fun header_rejectsInvalidMagic() {
        val buf = ByteBuffer.allocate(ProtocolConstants.HEADER_SIZE)
        buf.putShort(0x1234)
        buf.position(0)
        PacketHeader.readFrom(buf)
    }

    @Test
    fun clockSyncPong_computesRttAndOffset() {
        val pong = ClockSyncPong(t1 = 1_000L, t2 = 5_020L, t3 = 5_030L)
        val t4 = 1_050L
        assertEquals(40L, pong.computeRttUs(t4))
        assertEquals(4_000L, pong.computeOffsetUs(t4))

        val buf = ByteBuffer.allocate(ClockSyncPong.SIZE)
        pong.writeTo(buf)
        buf.flip()
        assertEquals(pong, ClockSyncPong.readFrom(buf))
    }

    @Test
    fun videoAndAudioHeaders_roundTrip() {
        val v = VideoChunkHeader(frameId = 99, chunkIndex = 1, chunkCount = 4, codecFlags = 1, width = 1280, height = 720)
        val vBuf = ByteBuffer.allocate(VideoChunkHeader.SIZE)
        v.writeTo(vBuf)
        vBuf.flip()
        assertEquals(v, VideoChunkHeader.readFrom(vBuf))

        val a = AudioFrameHeader(sampleRateDiv100 = 480, channels = 2, frameDurationMs = 20)
        val aBuf = ByteBuffer.allocate(AudioFrameHeader.SIZE)
        a.writeTo(aBuf)
        aBuf.flip()
        assertEquals(a, AudioFrameHeader.readFrom(aBuf))
    }

    @Test
    fun touchMouseKey_roundTrip() {
        val t = TouchEventPayload(TouchEventPayload.ACTION_DOWN, 0, 32768, 16384)
        val tBuf = ByteBuffer.allocate(TouchEventPayload.SIZE)
        t.writeTo(tBuf); tBuf.flip()
        assertEquals(t, TouchEventPayload.readFrom(tBuf))

        val m = MouseEventPayload(0, 1, -12, 34, 0, -2)
        val mBuf = ByteBuffer.allocate(MouseEventPayload.SIZE)
        m.writeTo(mBuf); mBuf.flip()
        assertEquals(m, MouseEventPayload.readFrom(mBuf))

        val k = KeyEventPayload(0, 0x08, 0x24)
        val kBuf = ByteBuffer.allocate(KeyEventPayload.SIZE)
        k.writeTo(kBuf); kBuf.flip()
        assertEquals(k, KeyEventPayload.readFrom(kBuf))
    }
}
