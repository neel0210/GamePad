package com.pokepad.remote.net

import android.os.Build
import android.util.Base64
import android.util.Log
import com.pokepad.remote.crypto.CryptoEngine
import com.pokepad.remote.discovery.DiscoveredHost
import com.pokepad.remote.discovery.TransportType
import com.pokepad.remote.protocol.Channel
import com.pokepad.remote.protocol.ClockSyncPong
import com.pokepad.remote.protocol.ControlMsg
import com.pokepad.remote.protocol.GamepadState
import com.pokepad.remote.protocol.InputMsg
import com.pokepad.remote.protocol.MouseEventPayload
import com.pokepad.remote.protocol.PacketHeader
import com.pokepad.remote.protocol.ProtocolConstants
import com.pokepad.remote.protocol.TouchEventPayload
import com.pokepad.remote.protocol.VideoChunkHeader
import com.pokepad.remote.security.TrustedHost
import com.pokepad.remote.video.FrameReassembler
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.DataInputStream
import java.io.DataOutputStream
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.ByteOrder
import javax.inject.Inject
import javax.inject.Singleton

@Singleton
class RemoteSessionClient @Inject constructor(
    private val latencyTracker: TransportLatencyTracker
) {
    companion object {
        private const val TAG = "PokePadNet"
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    @OptIn(ExperimentalCoroutinesApi::class)
    private val inputDispatcher = Dispatchers.IO.limitedParallelism(1)
    private var udpSocket: DatagramSocket? = null
    private var hostAddress: InetAddress? = null
    private var hostPort: Int = 47890
    private var sessionKey: ByteArray? = null
    private var rxJob: Job? = null
    private var pingJob: Job? = null
    private var inputSeq = 0L
    private var controlSeq = 0L
    private val inputSerializer = ZeroAllocInputSerializer()
    @Volatile private var lastGamepadState = GamepadState()
    @Volatile private var lastInputSentMs = 0L
    @Volatile private var lastPongMs = 0L
    @Volatile private var sessionStartedMs = 0L
    @Volatile private var sessionGeneration = 0L
    @Volatile private var disconnectedGen = -1L

    var onHostDisconnected: ((String) -> Unit)? = null

    suspend fun pairWithHost(
        address: String,
        port: Int,
        pin: String,
        hostName: String
    ): Result<TrustedHost> = withContext(Dispatchers.IO) {
        runCatching {
            val socket = Socket()
            socket.connect(InetSocketAddress(address, port), 5000)
            socket.soTimeout = 5000
            socket.use { sock ->
                val out = DataOutputStream(sock.getOutputStream())
                val inp = DataInputStream(sock.getInputStream())

                val clientKeys = CryptoEngine.generateX25519KeyPair()
                val deviceNameBytes = localDeviceLabel().toByteArray(Charsets.UTF_8).let {
                    if (it.size > 48) it.copyOf(48) else it
                }
                val pairReqPayload = ByteArray(32 + 2 + deviceNameBytes.size)
                clientKeys.publicKey.copyInto(pairReqPayload, destinationOffset = 0)
                pairReqPayload[32] = ((deviceNameBytes.size shr 8) and 0xFF).toByte()
                pairReqPayload[33] = (deviceNameBytes.size and 0xFF).toByte()
                deviceNameBytes.copyInto(pairReqPayload, destinationOffset = 34)
                writeTcpFrame(
                    out,
                    Channel.CONTROL,
                    ControlMsg.PAIR_REQUEST,
                    ++controlSeq,
                    pairReqPayload
                )

                val (chHdr, chPayload) = readTcpFrame(inp)
                require(chHdr.msgType == ControlMsg.PAIR_CHALLENGE && chPayload.size == 80) {
                    "Unexpected PAIR_CHALLENGE (${chPayload.size}B)"
                }
                val hostPub = chPayload.copyOfRange(0, 32)
                val salt = chPayload.copyOfRange(32, 48)
                val hostProof = chPayload.copyOfRange(48, 80)

                val secret = CryptoEngine.computeSharedSecret(clientKeys.privateKey, hostPub)
                val derivedKey = CryptoEngine.deriveSessionKey(secret, salt, pin)
                val expectedHostProof = CryptoEngine.computePairingProof(
                    derivedKey, "host", clientKeys.publicKey, hostPub
                )
                require(hostProof.contentEquals(expectedHostProof)) {
                    "Invalid 6-digit PIN"
                }

                val clientProof = CryptoEngine.computePairingProof(
                    derivedKey, "client", clientKeys.publicKey, hostPub
                )
                writeTcpFrame(out, Channel.CONTROL, ControlMsg.PAIR_VERIFY, ++controlSeq, clientProof)

                val (resHdr, resPayload) = readTcpFrame(inp)
                require(resHdr.msgType == ControlMsg.PAIR_RESULT && resPayload.isNotEmpty() && resPayload[0] == 0.toByte()) {
                    "Host rejected pairing"
                }

                Log.i(TAG, "Paired with $hostName ($address:$port)")
                TrustedHost(
                    id = "wifi:$address:$port",
                    name = hostName,
                    address = address,
                    port = port,
                    sessionKeyBase64 = Base64.encodeToString(derivedKey, Base64.NO_WRAP)
                )
            }
        }
    }

    fun startUdpSession(
        host: DiscoveredHost,
        trustedKeyBase64: String?,
        onVideoFrame: (ByteArray, Long, Boolean) -> Unit
    ) {
        stopSession(sendNotice = false)
        val gen = ++sessionGeneration
        scope.launch {
            runCatching {
                val addr = InetAddress.getByName(host.address)
                val sock = DatagramSocket()
                sock.soTimeout = 2000
                udpSocket = sock
                hostAddress = addr
                hostPort = if (host.port > 0) host.port else 47890
                sessionKey = trustedKeyBase64?.let { Base64.decode(it, Base64.DEFAULT) }
                sessionStartedMs = System.currentTimeMillis()
                lastPongMs = 0L
                latencyTracker.setActiveTransport(host.transport)
                Log.i(TAG, "UDP session started -> ${host.address}:$hostPort (encrypted=${sessionKey != null})")

                val reassembler = FrameReassembler(
                    onFrameComplete = { _, data, isKeyframe ->
                        onVideoFrame(data, System.nanoTime() / 1000L, isKeyframe)
                    },
                    onKeyframeNeeded = { lastGood -> sendKeyframeRequest(lastGood) }
                )

                rxJob = scope.launch {
                    val buf = ByteArray(1500)
                    val pkt = DatagramPacket(buf, buf.size)
                    while (isActive && sessionGeneration == gen) {
                        val ok = runCatching { sock.receive(pkt) }.isSuccess
                        if (!ok) continue
                        handleIncomingUdp(gen, pkt.data, pkt.length, reassembler)
                    }
                }

                pingJob = scope.launch {
                    var tick = 0
                    while (isActive && sessionGeneration == gen) {
                        if (tick % 4 == 0) {
                            sendClockSyncPing()
                        }
                        val nowMs = System.currentTimeMillis()
                        if (nowMs - lastInputSentMs >= 250L) {
                            sendGamepad(lastGamepadState)
                        }
                        val alive = if (lastPongMs > 0L) {
                            (nowMs - lastPongMs) <= 3000L
                        } else {
                            (nowMs - sessionStartedMs) <= 3500L
                        }
                        latencyTracker.setHostAlive(alive)
                        if (!alive) {
                            signalHostDisconnected(gen, "Host disconnected or unreachable")
                            break
                        }
                        tick++
                        delay(250L)
                    }
                }
            }.onFailure {
                Log.e(TAG, "Failed to start UDP session: ${it.message}")
                signalHostDisconnected(gen, "Failed to reach host")
            }
        }
    }

    fun sendGamepad(state: GamepadState) {
        lastGamepadState = state
        val sock = udpSocket ?: return
        val addr = hostAddress ?: return
        scope.launch(inputDispatcher) {
            val nowUs = System.nanoTime() / 1000L
            val raw = inputSerializer.serializeGamepadBytes(state, nowUs)
            lastInputSentMs = System.currentTimeMillis()
            sendProtectedUdp(sock, addr, hostPort, raw)
        }
    }

    fun sendNdsTouch(touch: TouchEventPayload) {
        val sock = udpSocket ?: return
        val addr = hostAddress ?: return
        scope.launch(inputDispatcher) {
            val seq = ++inputSeq
            val nowUs = System.nanoTime() / 1000L
            val hdr = PacketHeader(Channel.INPUT, InputMsg.TOUCH_EVENT, 0, seq, nowUs, TouchEventPayload.SIZE)
            val bb = ByteBuffer.allocate(ProtocolConstants.HEADER_SIZE + TouchEventPayload.SIZE).order(ByteOrder.BIG_ENDIAN)
            hdr.writeTo(bb)
            touch.writeTo(bb)
            sendProtectedUdp(sock, addr, hostPort, bb.array())
        }
    }

    fun sendMouse(mouse: MouseEventPayload) {
        val sock = udpSocket ?: return
        val addr = hostAddress ?: return
        scope.launch(inputDispatcher) {
            val seq = ++inputSeq
            val nowUs = System.nanoTime() / 1000L
            val hdr = PacketHeader(Channel.INPUT, InputMsg.MOUSE_EVENT, 0, seq, nowUs, MouseEventPayload.SIZE)
            val bb = ByteBuffer.allocate(ProtocolConstants.HEADER_SIZE + MouseEventPayload.SIZE).order(ByteOrder.BIG_ENDIAN)
            hdr.writeTo(bb)
            mouse.writeTo(bb)
            lastInputSentMs = System.currentTimeMillis()
            sendProtectedUdp(sock, addr, hostPort, bb.array())
        }
    }

    fun sendClipboard(text: String) {
        val sock = udpSocket ?: return
        val addr = hostAddress ?: return
        val bytes = text.toByteArray(Charsets.UTF_8)
        if (bytes.isEmpty() || bytes.size > 1200) return
        scope.launch(inputDispatcher) {
            val seq = ++controlSeq
            val nowUs = System.nanoTime() / 1000L
            val hdr = PacketHeader(Channel.CONTROL, ControlMsg.CLIPBOARD_SYNC, 0, seq, nowUs, bytes.size)
            val bb = ByteBuffer.allocate(ProtocolConstants.HEADER_SIZE + bytes.size).order(ByteOrder.BIG_ENDIAN)
            hdr.writeTo(bb)
            bb.put(bytes)
            sendProtectedUdp(sock, addr, hostPort, bb.array())
        }
    }

    private fun sendClockSyncPing() {
        val sock = udpSocket ?: return
        val addr = hostAddress ?: return
        val seq = ++controlSeq
        val t1 = System.nanoTime() / 1000L
        val hdr = PacketHeader(Channel.CONTROL, ControlMsg.CLOCK_SYNC_PING, 0, seq, t1, 8)
        val bb = ByteBuffer.allocate(ProtocolConstants.HEADER_SIZE + 8).order(ByteOrder.BIG_ENDIAN)
        hdr.writeTo(bb)
        bb.putLong(t1)
        sendProtectedUdp(sock, addr, hostPort, bb.array())
    }

    private fun sendKeyframeRequest(lastGoodFrameId: Int) {
        val sock = udpSocket ?: return
        val addr = hostAddress ?: return
        val seq = ++controlSeq
        val t1 = System.nanoTime() / 1000L
        val hdr = PacketHeader(Channel.CONTROL, ControlMsg.KEYFRAME_REQUEST, 0, seq, t1, 4)
        val bb = ByteBuffer.allocate(ProtocolConstants.HEADER_SIZE + 4).order(ByteOrder.BIG_ENDIAN)
        hdr.writeTo(bb)
        bb.putInt(lastGoodFrameId)
        sendProtectedUdp(sock, addr, hostPort, bb.array())
    }

    private fun sendProtectedUdp(sock: DatagramSocket, addr: InetAddress, port: Int, plainPacket: ByteArray) {
        val key = sessionKey
        val wire = if (key != null) {
            val hdrBytes = plainPacket.copyOfRange(0, ProtocolConstants.HEADER_SIZE)
            hdrBytes[5] = (hdrBytes[5].toInt() or ProtocolConstants.FLAG_ENCRYPTED.toInt()).toByte()
            val hdr = PacketHeader.readFrom(ByteBuffer.wrap(hdrBytes))
            val pt = plainPacket.copyOfRange(ProtocolConstants.HEADER_SIZE, plainPacket.size)
            val nonce = CryptoEngine.buildNonce(hdr.channel.id, CryptoEngine.DIRECTION_PHONE_TO_MAC, hdr.sequence)
            val ct = CryptoEngine.encrypt(key, nonce, pt, hdrBytes)
            hdrBytes + ct
        } else {
            plainPacket
        }
        runCatching { sock.send(DatagramPacket(wire, wire.size, addr, port)) }
    }

    private fun handleIncomingUdp(gen: Long, data: ByteArray, length: Int, reassembler: FrameReassembler) {
        if (length < ProtocolConstants.HEADER_SIZE) return
        val hdr = runCatching { PacketHeader.readFrom(ByteBuffer.wrap(data, 0, length)) }.getOrNull() ?: return
        val isEnc = (hdr.flags.toInt() and ProtocolConstants.FLAG_ENCRYPTED.toInt()) != 0
        val payload = if (isEnc) {
            val key = sessionKey ?: return
            val aad = data.copyOfRange(0, ProtocolConstants.HEADER_SIZE)
            val ct = data.copyOfRange(ProtocolConstants.HEADER_SIZE, length)
            val nonce = CryptoEngine.buildNonce(hdr.channel.id, CryptoEngine.DIRECTION_MAC_TO_PHONE, hdr.sequence)
            runCatching { CryptoEngine.decrypt(key, nonce, ct, aad) }.getOrNull() ?: return
        } else {
            data.copyOfRange(ProtocolConstants.HEADER_SIZE, length)
        }

        when (hdr.channel) {
            Channel.CONTROL -> when (hdr.msgType) {
                ControlMsg.CLOCK_SYNC_PONG -> if (payload.size >= ClockSyncPong.SIZE) {
                    val pong = ClockSyncPong.readFrom(ByteBuffer.wrap(payload))
                    val t4 = System.nanoTime() / 1000L
                    val rttMs = (pong.computeRttUs(t4).coerceAtLeast(0L)) / 1000f
                    lastPongMs = System.currentTimeMillis()
                    latencyTracker.setHostAlive(true)
                    latencyTracker.recordRtt(TransportType.WIFI, rttMs)
                }
                ControlMsg.DISCONNECT -> {
                    Log.i(TAG, "Received DISCONNECT from host")
                    signalHostDisconnected(gen, "Disconnected by host")
                }
            }
            Channel.VIDEO -> if (payload.size > VideoChunkHeader.SIZE) {
                val bb = ByteBuffer.wrap(payload)
                val vHdr = VideoChunkHeader.readFrom(bb)
                val frag = ByteArray(bb.remaining())
                bb.get(frag)
                reassembler.onChunk(vHdr, frag)
            }
            else -> {}
        }
    }

    private fun localDeviceLabel(): String {
        val mfg = Build.MANUFACTURER.orEmpty().trim()
        val model = Build.MODEL.orEmpty().trim()
        val combined = when {
            model.isEmpty() -> mfg.ifEmpty { "Android Device" }
            mfg.isEmpty() || model.startsWith(mfg, ignoreCase = true) -> model
            else -> "$mfg $model"
        }
        return combined.replaceFirstChar { it.uppercase() }
    }

    private fun writeTcpFrame(out: DataOutputStream, channel: Channel, msgType: Byte, seq: Long, payload: ByteArray) {
        val hdr = PacketHeader(channel, msgType, 0, seq, System.nanoTime() / 1000L, payload.size)
        val bb = ByteBuffer.allocate(ProtocolConstants.HEADER_SIZE + payload.size).order(ByteOrder.BIG_ENDIAN)
        hdr.writeTo(bb)
        bb.put(payload)
        val frame = bb.array()
        out.writeInt(frame.size)
        out.write(frame)
        out.flush()
    }

    private fun readTcpFrame(inp: DataInputStream): Pair<PacketHeader, ByteArray> {
        val len = inp.readInt()
        require(len in ProtocolConstants.HEADER_SIZE..65536) { "Invalid frame len: $len" }
        val buf = ByteArray(len)
        inp.readFully(buf)
        val hdr = PacketHeader.readFrom(ByteBuffer.wrap(buf))
        val payload = buf.copyOfRange(ProtocolConstants.HEADER_SIZE, len)
        return hdr to payload
    }

    private fun signalHostDisconnected(gen: Long, reason: String) {
        if (sessionGeneration != gen || disconnectedGen == gen) return
        disconnectedGen = gen
        stopSession(sendNotice = false)
        onHostDisconnected?.invoke(reason)
    }

    private fun buildProtectedUdpBytes(plainPacket: ByteArray, key: ByteArray?): ByteArray {
        if (key == null) return plainPacket
        val hdrBytes = plainPacket.copyOfRange(0, ProtocolConstants.HEADER_SIZE)
        hdrBytes[5] = (hdrBytes[5].toInt() or ProtocolConstants.FLAG_ENCRYPTED.toInt()).toByte()
        val hdr = PacketHeader.readFrom(ByteBuffer.wrap(hdrBytes))
        val pt = plainPacket.copyOfRange(ProtocolConstants.HEADER_SIZE, plainPacket.size)
        val nonce = CryptoEngine.buildNonce(hdr.channel.id, CryptoEngine.DIRECTION_PHONE_TO_MAC, hdr.sequence)
        val ct = CryptoEngine.encrypt(key, nonce, pt, hdrBytes)
        return hdrBytes + ct
    }

    fun stopSession(sendNotice: Boolean = true) {
        sessionGeneration++
        rxJob?.cancel()
        pingJob?.cancel()
        val sock = udpSocket
        val addr = hostAddress
        val port = hostPort
        val key = sessionKey
        udpSocket = null
        hostAddress = null
        sessionKey = null
        if (sock != null) {
            scope.launch(inputDispatcher) {
                if (sendNotice && addr != null) {
                    val seq = ++controlSeq
                    val nowUs = System.nanoTime() / 1000L
                    val hdr = PacketHeader(Channel.CONTROL, ControlMsg.DISCONNECT, 0, seq, nowUs, 0)
                    val bb = ByteBuffer.allocate(ProtocolConstants.HEADER_SIZE).order(ByteOrder.BIG_ENDIAN)
                    hdr.writeTo(bb)
                    val wire = buildProtectedUdpBytes(bb.array(), key)
                    repeat(2) {
                        runCatching { sock.send(DatagramPacket(wire, wire.size, addr, port)) }
                    }
                }
                runCatching { sock.close() }
            }
        }
    }
}
