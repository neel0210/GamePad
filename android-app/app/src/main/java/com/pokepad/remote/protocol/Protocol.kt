package com.pokepad.remote.protocol

import java.nio.ByteBuffer
import java.nio.ByteOrder

object ProtocolConstants {
    const val MAGIC: Short = 0x504B // "PK"
    const val VERSION: Byte = 0x01
    const val HEADER_SIZE = 24
    const val AEAD_TAG_SIZE = 16
    const val MAX_UDP_VIDEO_FRAGMENT = 1180

    const val FLAG_ENCRYPTED: Byte = 0x01
    const val FLAG_KEYFRAME_OR_SYNC: Byte = 0x02
    const val FLAG_FRAGMENTED: Byte = 0x04
    const val FLAG_ACK_REQUESTED: Byte = 0x08
}

enum class Channel(val id: Byte) {
    CONTROL(0x01),
    INPUT(0x02),
    VIDEO(0x03),
    AUDIO(0x04);

    companion object {
        fun fromId(id: Byte): Channel? = entries.firstOrNull { it.id == id }
    }
}

object ControlMsg {
    const val HELLO: Byte = 0x01
    const val PAIR_REQUEST: Byte = 0x02
    const val PAIR_CHALLENGE: Byte = 0x03
    const val PAIR_VERIFY: Byte = 0x04
    const val PAIR_RESULT: Byte = 0x05
    const val CLOCK_SYNC_PING: Byte = 0x06
    const val CLOCK_SYNC_PONG: Byte = 0x07
    const val SETTINGS_UPDATE: Byte = 0x08
    const val PROFILE_SWITCH: Byte = 0x09
    const val APP_LAUNCH: Byte = 0x0A
    const val HEARTBEAT: Byte = 0x0B
    const val DISCONNECT: Byte = 0x0C
    const val KEYFRAME_REQUEST: Byte = 0x0D
    const val CLIPBOARD_SYNC: Byte = 0x0E
}

object InputMsg {
    const val GAMEPAD_STATE: Byte = 0x01
    const val TOUCH_EVENT: Byte = 0x02
    const val MOUSE_EVENT: Byte = 0x03
    const val KEY_EVENT: Byte = 0x04
    const val MACRO_TRIGGER: Byte = 0x05
}

object VideoMsg {
    const val H264_NAL_CHUNK: Byte = 0x01
    const val HEVC_NAL_CHUNK: Byte = 0x02
    const val JPEG_PREVIEW_CHUNK: Byte = 0x03
}

object AudioMsg {
    const val OPUS_FRAME: Byte = 0x01
}

object ButtonMask {
    const val A = 1 shl 0
    const val B = 1 shl 1
    const val X = 1 shl 2
    const val Y = 1 shl 3
    const val L = 1 shl 4
    const val R = 1 shl 5
    const val ZL = 1 shl 6
    const val ZR = 1 shl 7
    const val START = 1 shl 8
    const val SELECT = 1 shl 9
    const val HOME = 1 shl 10
    const val DPAD_UP = 1 shl 11
    const val DPAD_DOWN = 1 shl 12
    const val DPAD_LEFT = 1 shl 13
    const val DPAD_RIGHT = 1 shl 14
    const val L3 = 1 shl 15
    const val R3 = 1 shl 16
    const val SAVE_STATE = 1 shl 17
    const val LOAD_STATE = 1 shl 18
    const val SCREENSHOT = 1 shl 19
    const val MENU = 1 shl 20
}

data class PacketHeader(
    val channel: Channel,
    val msgType: Byte,
    val flags: Byte,
    val sequence: Long,
    val timestampUs: Long,
    val payloadLen: Int
) {
    fun writeTo(buf: ByteBuffer) {
        buf.order(ByteOrder.BIG_ENDIAN)
        buf.putShort(ProtocolConstants.MAGIC)
        buf.put(ProtocolConstants.VERSION)
        buf.put(channel.id)
        buf.put(msgType)
        buf.put(flags)
        buf.putLong(sequence)
        buf.putLong(timestampUs)
        buf.putShort((payloadLen and 0xFFFF).toShort())
    }

    companion object {
        fun readFrom(buf: ByteBuffer): PacketHeader {
            require(buf.remaining() >= ProtocolConstants.HEADER_SIZE) {
                "Buffer too short for header: ${buf.remaining()}"
            }
            buf.order(ByteOrder.BIG_ENDIAN)
            val magic = buf.short
            require(magic == ProtocolConstants.MAGIC) {
                "Invalid magic: 0x${magic.toInt().and(0xFFFF).toString(16)}"
            }
            val version = buf.get()
            require(version == ProtocolConstants.VERSION) {
                "Unsupported protocol version: $version"
            }
            val channelId = buf.get()
            val channel = Channel.fromId(channelId)
                ?: throw IllegalArgumentException("Unknown channel: $channelId")
            val msgType = buf.get()
            val flags = buf.get()
            val sequence = buf.long
            val timestampUs = buf.long
            val payloadLen = buf.short.toInt() and 0xFFFF
            return PacketHeader(channel, msgType, flags, sequence, timestampUs, payloadLen)
        }
    }
}

data class GamepadState(
    val buttons: Int = 0,
    val leftStickX: Short = 0,
    val leftStickY: Short = 0,
    val rightStickX: Short = 0,
    val rightStickY: Short = 0,
    val leftTrigger: Int = 0,
    val rightTrigger: Int = 0,
    val specialFlags: Short = 0
) {
    fun writeTo(buf: ByteBuffer) {
        buf.order(ByteOrder.BIG_ENDIAN)
        buf.putInt(buttons)
        buf.putShort(leftStickX)
        buf.putShort(leftStickY)
        buf.putShort(rightStickX)
        buf.putShort(rightStickY)
        buf.put((leftTrigger and 0xFF).toByte())
        buf.put((rightTrigger and 0xFF).toByte())
        buf.putShort(specialFlags)
    }

    companion object {
        const val SIZE = 16

        fun readFrom(buf: ByteBuffer): GamepadState {
            require(buf.remaining() >= SIZE) { "Buffer too short for GamepadState" }
            buf.order(ByteOrder.BIG_ENDIAN)
            return GamepadState(
                buttons = buf.int,
                leftStickX = buf.short,
                leftStickY = buf.short,
                rightStickX = buf.short,
                rightStickY = buf.short,
                leftTrigger = buf.get().toInt() and 0xFF,
                rightTrigger = buf.get().toInt() and 0xFF,
                specialFlags = buf.short
            )
        }
    }
}

data class TouchEventPayload(
    val action: Byte,
    val pointerId: Byte,
    val xNorm: Int,
    val yNorm: Int
) {
    fun writeTo(buf: ByteBuffer) {
        buf.order(ByteOrder.BIG_ENDIAN)
        buf.put(action)
        buf.put(pointerId)
        buf.putShort((xNorm and 0xFFFF).toShort())
        buf.putShort((yNorm and 0xFFFF).toShort())
    }

    companion object {
        const val SIZE = 6
        const val ACTION_DOWN: Byte = 0
        const val ACTION_MOVE: Byte = 1
        const val ACTION_UP: Byte = 2
        const val ACTION_CANCEL: Byte = 3

        fun readFrom(buf: ByteBuffer): TouchEventPayload {
            require(buf.remaining() >= SIZE) { "Buffer too short for TouchEventPayload" }
            buf.order(ByteOrder.BIG_ENDIAN)
            return TouchEventPayload(
                action = buf.get(),
                pointerId = buf.get(),
                xNorm = buf.short.toInt() and 0xFFFF,
                yNorm = buf.short.toInt() and 0xFFFF
            )
        }
    }
}

data class MouseEventPayload(
    val action: Byte,
    val button: Byte,
    val dx: Short,
    val dy: Short,
    val scrollX: Short,
    val scrollY: Short
) {
    fun writeTo(buf: ByteBuffer) {
        buf.order(ByteOrder.BIG_ENDIAN)
        buf.put(action)
        buf.put(button)
        buf.putShort(dx)
        buf.putShort(dy)
        buf.putShort(scrollX)
        buf.putShort(scrollY)
    }

    companion object {
        const val SIZE = 10

        fun readFrom(buf: ByteBuffer): MouseEventPayload {
            require(buf.remaining() >= SIZE) { "Buffer too short for MouseEventPayload" }
            buf.order(ByteOrder.BIG_ENDIAN)
            return MouseEventPayload(
                action = buf.get(),
                button = buf.get(),
                dx = buf.short,
                dy = buf.short,
                scrollX = buf.short,
                scrollY = buf.short
            )
        }
    }
}

data class KeyEventPayload(
    val action: Byte,
    val modifiers: Byte,
    val keyCode: Int
) {
    fun writeTo(buf: ByteBuffer) {
        buf.order(ByteOrder.BIG_ENDIAN)
        buf.put(action)
        buf.put(modifiers)
        buf.putShort((keyCode and 0xFFFF).toShort())
    }

    companion object {
        const val SIZE = 4

        fun readFrom(buf: ByteBuffer): KeyEventPayload {
            require(buf.remaining() >= SIZE) { "Buffer too short for KeyEventPayload" }
            buf.order(ByteOrder.BIG_ENDIAN)
            return KeyEventPayload(
                action = buf.get(),
                modifiers = buf.get(),
                keyCode = buf.short.toInt() and 0xFFFF
            )
        }
    }
}

data class ClockSyncPong(
    val t1: Long,
    val t2: Long,
    val t3: Long
) {
    fun computeRttUs(t4: Long): Long = (t4 - t1) - (t3 - t2)
    fun computeOffsetUs(t4: Long): Long = ((t2 - t1) + (t3 - t4)) / 2L

    fun writeTo(buf: ByteBuffer) {
        buf.order(ByteOrder.BIG_ENDIAN)
        buf.putLong(t1)
        buf.putLong(t2)
        buf.putLong(t3)
    }

    companion object {
        const val SIZE = 24

        fun readFrom(buf: ByteBuffer): ClockSyncPong {
            require(buf.remaining() >= SIZE) { "Buffer too short for ClockSyncPong" }
            buf.order(ByteOrder.BIG_ENDIAN)
            return ClockSyncPong(buf.long, buf.long, buf.long)
        }
    }
}

data class VideoChunkHeader(
    val frameId: Int,
    val chunkIndex: Int,
    val chunkCount: Int,
    val codecFlags: Byte,
    val width: Int,
    val height: Int
) {
    fun writeTo(buf: ByteBuffer) {
        buf.order(ByteOrder.BIG_ENDIAN)
        buf.putInt(frameId)
        buf.putShort((chunkIndex and 0xFFFF).toShort())
        buf.putShort((chunkCount and 0xFFFF).toShort())
        buf.put(codecFlags)
        buf.put(0)
        buf.putShort((width and 0xFFFF).toShort())
        buf.putShort((height and 0xFFFF).toShort())
    }

    companion object {
        const val SIZE = 14

        fun readFrom(buf: ByteBuffer): VideoChunkHeader {
            require(buf.remaining() >= SIZE) { "Buffer too short for VideoChunkHeader" }
            buf.order(ByteOrder.BIG_ENDIAN)
            val frameId = buf.int
            val chunkIndex = buf.short.toInt() and 0xFFFF
            val chunkCount = buf.short.toInt() and 0xFFFF
            val codecFlags = buf.get()
            buf.get() // reserved
            val width = buf.short.toInt() and 0xFFFF
            val height = buf.short.toInt() and 0xFFFF
            return VideoChunkHeader(frameId, chunkIndex, chunkCount, codecFlags, width, height)
        }
    }
}

data class AudioFrameHeader(
    val sampleRateDiv100: Int,
    val channels: Int,
    val frameDurationMs: Int
) {
    fun writeTo(buf: ByteBuffer) {
        buf.order(ByteOrder.BIG_ENDIAN)
        buf.putShort((sampleRateDiv100 and 0xFFFF).toShort())
        buf.put((channels and 0xFF).toByte())
        buf.put((frameDurationMs and 0xFF).toByte())
        buf.putShort(0)
    }

    companion object {
        const val SIZE = 6

        fun readFrom(buf: ByteBuffer): AudioFrameHeader {
            require(buf.remaining() >= SIZE) { "Buffer too short for AudioFrameHeader" }
            buf.order(ByteOrder.BIG_ENDIAN)
            val srDiv = buf.short.toInt() and 0xFFFF
            val ch = buf.get().toInt() and 0xFF
            val dur = buf.get().toInt() and 0xFF
            buf.short // reserved
            return AudioFrameHeader(srDiv, ch, dur)
        }
    }
}
