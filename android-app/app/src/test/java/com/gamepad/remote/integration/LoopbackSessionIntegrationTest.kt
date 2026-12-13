package com.gamepad.remote.integration

import com.gamepad.remote.crypto.CryptoEngine
import com.gamepad.remote.crypto.ReplayGuard
import com.gamepad.remote.protocol.ButtonMask
import com.gamepad.remote.protocol.Channel
import com.gamepad.remote.protocol.ClockSyncPong
import com.gamepad.remote.protocol.ControlMsg
import com.gamepad.remote.protocol.GamepadState
import com.gamepad.remote.protocol.InputMsg
import com.gamepad.remote.protocol.PacketHeader
import com.gamepad.remote.protocol.ProtocolConstants
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.nio.ByteBuffer
import java.util.concurrent.Executors

/**
 * End-to-end loopback integration test (Fake Host <-> Fake Android Client)
 * over real local UDP sockets using Protocol v2 SPAKE2-P256 + HKDF + ChaCha20-Poly1305.
 */
class LoopbackSessionIntegrationTest {

    @Test
    fun loopbackV2Spake2EncryptedGamepadAndClockSync_succeeds() {
        val pinSecret = "739204".toByteArray(Charsets.UTF_8)
        val w = CryptoEngine.deriveSpake2W(pinSecret, ProtocolConstants.AUTH_MODE_PIN)
        val start = CryptoEngine.spake2ClientStart(w)
        val hostSpake = CryptoEngine.spake2HostRespond(w, start.pA)
        val cliSpake = CryptoEngine.spake2ClientCompute(w, start.x, start.pA, hostSpake.pB)

        assertTrue(CryptoEngine.constantTimeEquals(cliSpake.clientMac, hostSpake.expectedClientMac))
        assertTrue(CryptoEngine.constantTimeEquals(cliSpake.expectedHostMac, hostSpake.hostMac))

        val cNonce = CryptoEngine.randomBytes(16)
        val hNonce = CryptoEngine.randomBytes(16)
        val devId = CryptoEngine.randomBytes(16)

        val rootCli = CryptoEngine.deriveRootPsk(cliSpake.ke, cNonce, hNonce, devId)
        val rootHost = CryptoEngine.deriveRootPsk(hostSpake.ke, cNonce, hNonce, devId)
        val cliKeys = CryptoEngine.deriveDirectionalKeys(rootCli, cNonce, hNonce)
        val hostKeys = CryptoEngine.deriveDirectionalKeys(rootHost, cNonce, hNonce)

        val hostSocket = DatagramSocket(0, InetAddress.getByName("127.0.0.1"))
        val clientSocket = DatagramSocket(0, InetAddress.getByName("127.0.0.1"))
        hostSocket.soTimeout = 3000
        clientSocket.soTimeout = 3000

        val replayGuard = ReplayGuard()
        var receivedGamepad: GamepadState? = null
        val executor = Executors.newSingleThreadExecutor()

        val hostFuture = executor.submit {
            val rxBuf = ByteArray(1500)
            val rxPacket = DatagramPacket(rxBuf, rxBuf.size)
            // 1. Receive encrypted GAMEPAD_STATE
            hostSocket.receive(rxPacket)
            val bb = ByteBuffer.wrap(rxPacket.data, 0, rxPacket.length)
            val hdr = PacketHeader.readFrom(bb)
            assertTrue(hdr.flags == ProtocolConstants.FLAG_ENCRYPTED)
            assertTrue(replayGuard.accept(hdr.sequence))
            val aad = rxPacket.data.copyOfRange(0, ProtocolConstants.HEADER_SIZE)
            val ct = rxPacket.data.copyOfRange(ProtocolConstants.HEADER_SIZE, rxPacket.length)
            val nonce = CryptoEngine.buildNonce(CryptoEngine.DIRECTION_PHONE_TO_HOST, hdr.sequence)
            val pt = CryptoEngine.decrypt(hostKeys.c2hKey, nonce, ct, aad)
            receivedGamepad = GamepadState.readFrom(ByteBuffer.wrap(pt))

            // Duplicate sequence 1 must be rejected!
            assertFalse(replayGuard.accept(hdr.sequence))

            // 2. Receive CLOCK_SYNC_PING and reply with encrypted CLOCK_SYNC_PONG
            hostSocket.receive(rxPacket)
            val pingBb = ByteBuffer.wrap(rxPacket.data, 0, rxPacket.length)
            val pingHdr = PacketHeader.readFrom(pingBb)
            assertTrue(replayGuard.accept(pingHdr.sequence))
            val pingAad = rxPacket.data.copyOfRange(0, ProtocolConstants.HEADER_SIZE)
            val pingCt = rxPacket.data.copyOfRange(ProtocolConstants.HEADER_SIZE, rxPacket.length)
            val pingNonce = CryptoEngine.buildNonce(CryptoEngine.DIRECTION_PHONE_TO_HOST, pingHdr.sequence)
            val pingPt = CryptoEngine.decrypt(hostKeys.c2hKey, pingNonce, pingCt, pingAad)
            val t1 = ByteBuffer.wrap(pingPt).long

            val pong = ClockSyncPong(t1 = t1, t2 = t1 + 100, t3 = t1 + 150)
            val pongPt = ByteBuffer.allocate(ClockSyncPong.SIZE).also { pong.writeTo(it) }.array()
            val pongHdr = PacketHeader(Channel.CONTROL, ControlMsg.CLOCK_SYNC_PONG, ProtocolConstants.FLAG_ENCRYPTED, 1L, t1 + 150, ClockSyncPong.SIZE)
            val pongHdrBytes = pongHdr.toBytes()
            val pongNonce = CryptoEngine.buildNonce(CryptoEngine.DIRECTION_HOST_TO_PHONE, 1L)
            val pongCt = CryptoEngine.encrypt(hostKeys.h2cKey, pongNonce, pongPt, pongHdrBytes)
            val wirePong = pongHdrBytes + pongCt
            hostSocket.send(DatagramPacket(wirePong, wirePong.size, rxPacket.address, rxPacket.port))
        }

        // Client sends encrypted GAMEPAD_STATE (seq = 1)
        val state = GamepadState(buttons = ButtonMask.A or ButtonMask.START)
        val pt = ByteBuffer.allocate(GamepadState.SIZE).also { state.writeTo(it) }.array()
        val hdr = PacketHeader(Channel.INPUT, InputMsg.GAMEPAD_STATE, ProtocolConstants.FLAG_ENCRYPTED, 1L, 50_000L, GamepadState.SIZE)
        val hdrBytes = hdr.toBytes()
        val nonce = CryptoEngine.buildNonce(CryptoEngine.DIRECTION_PHONE_TO_HOST, 1L)
        val ct = CryptoEngine.encrypt(cliKeys.c2hKey, nonce, pt, hdrBytes)
        val wire = hdrBytes + ct
        clientSocket.send(DatagramPacket(wire, wire.size, InetAddress.getByName("127.0.0.1"), hostSocket.localPort))

        // Client sends encrypted CLOCK_SYNC_PING (seq = 2 on same counter)
        val t1 = 1_000_000L
        val pingPt = ByteBuffer.allocate(8).putLong(t1).array()
        val pingHdr = PacketHeader(Channel.CONTROL, ControlMsg.CLOCK_SYNC_PING, ProtocolConstants.FLAG_ENCRYPTED, 2L, t1, 8)
        val pingHdrBytes = pingHdr.toBytes()
        val pingNonce = CryptoEngine.buildNonce(CryptoEngine.DIRECTION_PHONE_TO_HOST, 2L)
        val pingCt = CryptoEngine.encrypt(cliKeys.c2hKey, pingNonce, pingPt, pingHdrBytes)
        val wirePing = pingHdrBytes + pingCt
        clientSocket.send(DatagramPacket(wirePing, wirePing.size, InetAddress.getByName("127.0.0.1"), hostSocket.localPort))

        // Client receives PONG
        val pongRx = ByteArray(1500)
        val pongPacket = DatagramPacket(pongRx, pongRx.size)
        clientSocket.receive(pongPacket)
        val pongHdr = PacketHeader.readFrom(ByteBuffer.wrap(pongPacket.data, 0, pongPacket.length))
        val pongAad = pongPacket.data.copyOfRange(0, ProtocolConstants.HEADER_SIZE)
        val pongCt = pongPacket.data.copyOfRange(ProtocolConstants.HEADER_SIZE, pongPacket.length)
        val pongNonce = CryptoEngine.buildNonce(CryptoEngine.DIRECTION_HOST_TO_PHONE, pongHdr.sequence)
        val openedPong = ClockSyncPong.readFrom(ByteBuffer.wrap(CryptoEngine.decrypt(cliKeys.h2cKey, pongNonce, pongCt, pongAad)))

        hostFuture.get()
        hostSocket.close()
        clientSocket.close()
        executor.shutdown()

        assertEquals(state, receivedGamepad)
        assertEquals(t1, openedPong.t1)
    }
}
