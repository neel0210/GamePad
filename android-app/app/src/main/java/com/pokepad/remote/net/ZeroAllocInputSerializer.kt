package com.pokepad.remote.net

import com.pokepad.remote.protocol.Channel
import com.pokepad.remote.protocol.GamepadState
import com.pokepad.remote.protocol.InputMsg
import com.pokepad.remote.protocol.PacketHeader
import com.pokepad.remote.protocol.ProtocolConstants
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

    private var sequence = 0L

    @Synchronized
    fun serializeGamepad(state: GamepadState, timestampUs: Long): ByteBuffer {
        buffer.clear()
        val header = PacketHeader(
            channel = Channel.INPUT,
            msgType = InputMsg.GAMEPAD_STATE,
            flags = 0,
            sequence = ++sequence,
            timestampUs = timestampUs,
            payloadLen = GamepadState.SIZE
        )
        header.writeTo(buffer)
        state.writeTo(buffer)
        buffer.flip()
        return buffer
    }

    @Synchronized
    fun serializeGamepadBytes(state: GamepadState, timestampUs: Long): ByteArray {
        val buf = serializeGamepad(state, timestampUs)
        val out = ByteArray(buf.remaining())
        buf.get(out)
        return out
    }
}
