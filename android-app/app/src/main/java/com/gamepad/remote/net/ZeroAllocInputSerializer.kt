package com.gamepad.remote.net

import com.gamepad.remote.protocol.Channel
import com.gamepad.remote.protocol.GamepadState
import com.gamepad.remote.protocol.InputMsg
import com.gamepad.remote.protocol.PacketHeader
import com.gamepad.remote.protocol.ProtocolConstants
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Reuses a single pre-allocated direct/heap ByteBuffer on the input hot path
 * to avoid per-frame GC allocations.
 */
class ZeroAllocInputSerializer {
    private val buffer = ByteBuffer
        .allocate(ProtocolConstants.HEADER_SIZE + GamepadState.SIZE)
        .order(ByteOrder.BIG_ENDIAN)

    @Synchronized
    fun serializeGamepad(state: GamepadState, sequence: Long, timestampUs: Long): ByteBuffer {
        buffer.clear()
        val header = PacketHeader(
            channel = Channel.INPUT,
            msgType = InputMsg.GAMEPAD_STATE,
            flags = 0,
            sequence = sequence,
            timestampUs = timestampUs,
            payloadLen = GamepadState.SIZE
        )
        header.writeTo(buffer)
        state.writeTo(buffer)
        buffer.flip()
        return buffer
    }

    @Synchronized
    fun serializeGamepadBytes(state: GamepadState, sequence: Long, timestampUs: Long): ByteArray {
        val buf = serializeGamepad(state, sequence, timestampUs)
        val out = ByteArray(buf.remaining())
        buf.get(out)
        return out
    }
}
