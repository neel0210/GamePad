package com.pokepad.remote.integration

import com.pokepad.remote.crypto.CryptoEngine
import com.pokepad.remote.crypto.ReplayGuard
import com.pokepad.remote.protocol.ButtonMask
import com.pokepad.remote.protocol.Channel
import com.pokepad.remote.protocol.ClockSyncPong
import com.pokepad.remote.protocol.ControlMsg
import com.pokepad.remote.protocol.GamepadState
import com.pokepad.remote.protocol.InputMsg
import com.pokepad.remote.protocol.PacketHeader
import com.pokepad.remote.protocol.ProtocolConstants
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.nio.ByteBuffer
import java.util.concurrent.Executors

/**
 * End-to-end loopback integration test (Fake Mac Host <-> Fake Android Client)
 * over real local UDP sockets with X25519 + HKDF + ChaCha20-Poly1305 encryption.
 */
class LoopbackSessionIntegrationTest {

    @Test
    fun loopbackHandshakeEncryptedGamepadAndClockSync_succeeds() {
        val pin = "739204"
        val salt = CryptoEngine.randomBytes(16)
        val macKeys = CryptoEngine.generateX25519KeyPair()
        val phoneKeys = CryptoEngine.generateX25519KeyPair()

        val macSecret = CryptoEngine.computeSharedSecret(macKeys.privateKey, phoneKeys.publicKey)
        val phoneSecret = CryptoEngine.computeSharedSecret(phoneKeys.privateKey, macKeys.publicKey)

        val macSessionKey = CryptoEngine.deriveSessionKey(macSecret, salt, pin)
        val phoneSessionKey = CryptoEngine.deriveSessionKey(phoneSecret, salt, pin)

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
            assertTrue(replayGuard.accept(hdr.sequence))
            val aad = rxPacket.data.copyOfRange(0, ProtocolConstants.HEADER_SIZE)
            val ct = rxPacket.data.copyOfRange(ProtocolConstants.HEADER_SIZE, rxPacket.length)
            val nonce = CryptoEngine.buildNonce(hdr.channel.id, CryptoEngine.DIRECTION_PHONE_TO_MAC, hdr.sequence)
            val pt = CryptoEngine.decrypt(macSessionKey, nonce, ct, aad)
            receivedGamepad = GamepadState.readFrom(ByteBuffer.wrap(pt))

            // 2. Receive CLOCK_SYNC_PING and reply with encrypted CLOCK_SYNC_PONG
            hostSocket.receive(rxPacket)
            val pingBb = ByteBuffer.wrap(rxPacket.data, 0, rxPacket.length)
            val pingHdr = PacketHeader.readFrom(pingBb)
            val pingAad = rxPacket.data.copyOfRange(0, ProtocolConstants.HEADER_SIZE)
            val pingCt = rxPacket.data.copyOfRange(ProtocolConstants.HEADER_SIZE, rxPacket.length)
            val pingNonce = CryptoEngine.buildNonce(pingHdr.channel.id, CryptoEngine.DIRECTION_PHONE_TO_MAC, pingHdr.sequence)
            val pingPt = CryptoEngine.decrypt(macSessionKey, pingNonce, pingCt, pingAad)
            val t1 = ByteBuffer.wrap(pingPt).long

            val pong = ClockSyncPong(t1 = t1, t2 = t1 + 100, t3 = t1 + 150)
            val pongPt = ByteBuffer.allocate(ClockSyncPong.SIZE).also { pong.writeTo(it) }.array()
            val pongHdr = PacketHeader(Channel.CONTROL, ControlMsg.CLOCK_SYNC_PONG, ProtocolConstants.FLAG_ENCRYPTED, 1L, t1 + 150, ClockSyncPong.SIZE)
            val pongHdrBytes = ByteBuffer.allocate(ProtocolConstants.HEADER_SIZE).also { pongHdr.writeTo(it) }.array()
            val pongNonce = CryptoEngine.buildNonce(Channel.CONTROL.id, CryptoEngine.DIRECTION_MAC_TO_PHONE, 1L)
            val pongCt = CryptoEngine.encrypt(macSessionKey, pongNonce, pongPt, pongHdrBytes)
            val wirePong = pongHdrBytes + pongCt
            hostSocket.send(DatagramPacket(wirePong, wirePong.size, rxPacket.address, rxPacket.port))
        }

        // Client sends encrypted GAMEPAD_STATE (A + Start)
        val state = GamepadState(buttons = ButtonMask.A or ButtonMask.START)
        val pt = ByteBuffer.allocate(GamepadState.SIZE).also { state.writeTo(it) }.array()
        val hdr = PacketHeader(Channel.INPUT, InputMsg.GAMEPAD_STATE, ProtocolConstants.FLAG_ENCRYPTED, 1L, 50_000L, GamepadState.SIZE)
        val hdrBytes = ByteBuffer.allocate(ProtocolConstants.HEADER_SIZE).also { hdr.writeTo(it) }.array()
        val nonce = CryptoEngine.buildNonce(Channel.INPUT.id, CryptoEngine.DIRECTION_PHONE_TO_MAC, 1L)
        val ct = CryptoEngine.encrypt(phoneSessionKey, nonce, pt, hdrBytes)
        val wire = hdrBytes + ct
        clientSocket.send(DatagramPacket(wire, wire.size, InetAddress.getByName("127.0.0.1"), hostSocket.localPort))

        // Client sends encrypted CLOCK_SYNC_PING
        val t1 = 1_000_000L
        val pingPt = ByteBuffer.allocate(8).putLong(t1).array()
        val pingHdr = PacketHeader(Channel.CONTROL, ControlMsg.CLOCK_SYNC_PING, ProtocolConstants.FLAG_ENCRYPTED, 2L, t1, 8)
        val pingHdrBytes = ByteBuffer.allocate(ProtocolConstants.HEADER_SIZE).also { pingHdr.writeTo(it) }.array()
        val pingNonce = CryptoEngine.buildNonce(Channel.CONTROL.id, CryptoEngine.DIRECTION_PHONE_TO_MAC, 2L)
        val pingCt = CryptoEngine.encrypt(phoneSessionKey, pingNonce, pingPt, pingHdrBytes)
        val wirePing = pingHdrBytes + pingCt
        clientSocket.send(DatagramPacket(wirePing, wirePing.size, InetAddress.getByName("127.0.0.1"), hostSocket.localPort))

        // Client receives PONG
        val pongRx = ByteArray(1500)
        val pongPacket = DatagramPacket(pongRx, pongRx.size)
        clientSocket.receive(pongPacket)
        val pongHdr = PacketHeader.readFrom(ByteBuffer.wrap(pongPacket.data, 0, pongPacket.length))
        val pongAad = pongPacket.data.copyOfRange(0, ProtocolConstants.HEADER_SIZE)
        val pongCt = pongPacket.data.copyOfRange(ProtocolConstants.HEADER_SIZE, pongPacket.length)
        val pongNonce = CryptoEngine.buildNonce(pongHdr.channel.id, CryptoEngine.DIRECTION_MAC_TO_PHONE, pongHdr.sequence)
        val openedPong = ClockSyncPong.readFrom(ByteBuffer.wrap(CryptoEngine.decrypt(phoneSessionKey, pongNonce, pongCt, pongAad)))

        hostFuture.get()
        hostSocket.close()
        clientSocket.close()
        executor.shutdown()

        assertEquals(state, receivedGamepad)
        assertEquals(t1, openedPong.t1)
    }
}
