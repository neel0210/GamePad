package com.gamepad.remote.net

import com.gamepad.remote.protocol.ProtocolConstants
import java.io.DataInputStream
import java.io.DataOutputStream

/**
 * Length-prefixed TCP framing shared by the handshake and the USB (ADB
 * loopback) session data plane: a 4-byte big-endian frame length followed by
 * exactly that many bytes (a v2 header + payload, AEAD-sealed on the session
 * data plane). Both hosts frame session traffic exactly this way; there is
 * no 2-byte variant.
 */
object TcpFrameFraming {
    const val MAX_FRAME_BYTES = 65_536

    fun writeFrame(out: DataOutputStream, frame: ByteArray) {
        require(frame.size in ProtocolConstants.HEADER_SIZE..MAX_FRAME_BYTES) {
            "Invalid TCP frame size: ${frame.size}"
        }
        out.writeInt(frame.size) // DataOutputStream is big-endian
        out.write(frame)
        out.flush()
    }

    /**
     * Reads one frame. Throws [IllegalArgumentException] on an out-of-range
     * length prefix (oversized, undersized, or negative) without consuming
     * the claimed body — the stream is desynced at that point and the caller
     * must close the connection rather than try to resync.
     */
    fun readFrame(inp: DataInputStream): ByteArray {
        val totalLen = inp.readInt()
        require(totalLen in ProtocolConstants.HEADER_SIZE..MAX_FRAME_BYTES) {
            "Invalid TCP frame size: $totalLen"
        }
        val buf = ByteArray(totalLen)
        inp.readFully(buf)
        return buf
    }
}
