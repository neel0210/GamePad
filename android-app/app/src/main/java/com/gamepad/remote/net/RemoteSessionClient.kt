package com.gamepad.remote.net

import android.os.Build
import android.util.Base64
import com.gamepad.remote.crypto.CryptoEngine
import com.gamepad.remote.crypto.DirectionalKeys
import com.gamepad.remote.crypto.ReplayGuard
import com.gamepad.remote.discovery.DiscoveredHost
import com.gamepad.remote.discovery.TransportType
import com.gamepad.remote.protocol.Channel
import com.gamepad.remote.protocol.ClockSyncPong
import com.gamepad.remote.protocol.ControlMsg
import com.gamepad.remote.protocol.GamepadState
import com.gamepad.remote.protocol.InputMsg
import com.gamepad.remote.protocol.MouseEventPayload
import com.gamepad.remote.protocol.PacketHeader
import com.gamepad.remote.protocol.ProtocolConstants
import com.gamepad.remote.protocol.TouchEventPayload
import com.gamepad.remote.security.TrustedHost
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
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
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.atomic.AtomicLong
import javax.inject.Inject
import javax.inject.Singleton

@Singleton
class RemoteSessionClient @Inject constructor(
    private val latencyTracker: TransportLatencyTracker
) {
    private companion object {
        const val HANDSHAKE_TIMEOUT_MS = 5_000
        const val MAX_CLIPBOARD_BYTES = 4096
        const val MAX_DEVICE_NAME_BYTES = 48
        const val UDP_RX_BUF_BYTES = 4096
        // 3 missed clock-sync pongs (2 s cadence) declare a USB link dead.
        const val USB_PONG_TIMEOUT_MS = 7_000L
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val inputSerializer = ZeroAllocInputSerializer()
    private val txSeq = AtomicLong(0L)
    private val rxReplay = ReplayGuard()

    @Volatile private var udpSocket: DatagramSocket? = null
    @Volatile private var usbTcpSocket: Socket? = null
    @Volatile private var usbTcpOut: DataOutputStream? = null
    @Volatile private var peerAddress: InetAddress? = null
    @Volatile private var peerPort: Int = ProtocolConstants.DEFAULT_HOST_PORT
    @Volatile private var activeTransport: TransportType = TransportType.WIFI
    @Volatile private var lastPongAtMs: Long = 0L
    @Volatile private var c2hKey: ByteArray? = null
    @Volatile private var h2cKey: ByteArray? = null

    private var txJob: Job? = null
    private var rxJob: Job? = null
    private var clockJob: Job? = null
    private val generation = AtomicLong(0L)

    @Volatile
    var onHostDisconnected: ((String) -> Unit)? = null

    @Volatile
    var onHostVersionReceived: ((String) -> Unit)? = null

    @Volatile
    var localAppVersion: String = "0.97.4"

    /**
     * Supplies the current lease body and signature for ENTITLEMENT, or null
     * when there is none to present. Set by the ViewModel; read at session
     * start so the lease is presented on every new session.
     */
    @Volatile
    var entitlementProvider: (() -> Pair<String, String>?)? = null

    /** Corrects latency/dead-link attribution after pairing over USB tethering. */
    fun setActiveTransportHint(transport: TransportType) {
        activeTransport = transport
    }

    private val txQueue = ArrayBlockingQueue<Pair<ByteArray, Boolean>>(128)

    suspend fun pairWithPin(
        address: String,
        port: Int,
        pin: String,
        hostName: String
    ): Result<TrustedHost> = pairInternal(
        address = address,
        port = port,
        authMode = ProtocolConstants.AUTH_MODE_PIN,
        secret = pin.toByteArray(Charsets.UTF_8),
        hostName = hostName
    )

    suspend fun pairWithQrSecret(
        address: String,
        port: Int,
        secretHex: String,
        hostName: String
    ): Result<TrustedHost> = runCatching {
        val secret = CryptoEngine.hexToBytes(secretHex)
        require(secret.size == 16) { "Invalid QR secret size" }
        secret
    }.fold(
        onSuccess = { secret ->
            pairInternal(
                address = address,
                port = port,
                authMode = ProtocolConstants.AUTH_MODE_QR_SECRET,
                secret = secret,
                hostName = hostName
            )
        },
        onFailure = { Result.failure(it) }
    )

    private suspend fun pairInternal(
        address: String,
        port: Int,
        authMode: Byte,
        secret: ByteArray,
        hostName: String
    ): Result<TrustedHost> = withContext(Dispatchers.IO) {
        runCatching {
            val w = CryptoEngine.deriveSpake2W(secret, authMode)
            secret.fill(0)
            val start = CryptoEngine.spake2ClientStart(w)
            val clientNonce = CryptoEngine.randomBytes(16)
            val deviceId = CryptoEngine.randomBytes(16)
            val nameBytes = deviceNameBytes()

            var resolvedPeer: InetAddress? = null
            var sessionKeys: DirectionalKeys? = null
            val trusted = Socket().use { sock ->
                sock.soTimeout = HANDSHAKE_TIMEOUT_MS
                sock.connect(InetSocketAddress(address, port), HANDSHAKE_TIMEOUT_MS)
                val out = DataOutputStream(sock.getOutputStream())
                val inp = DataInputStream(sock.getInputStream())

                // 1. PAIR_REQUEST: authMode(1) || clientNonce(16) || pA(65) || nameLen(2) || name
                val reqPayload = ByteBuffer.allocate(1 + 16 + 65 + 2 + nameBytes.size)
                    .order(ByteOrder.BIG_ENDIAN)
                    .put(authMode)
                    .put(clientNonce)
                    .put(start.pA)
                    .putShort(nameBytes.size.toShort())
                    .put(nameBytes)
                    .array()
                sendTcpFrame(out, ControlMsg.PAIR_REQUEST, 0L, reqPayload)

                // 2. PAIR_CHALLENGE: hostNonce(16) || pB(65)
                val chFrame = readTcpFrame(inp)
                val chHdr = PacketHeader.readFrom(ByteBuffer.wrap(chFrame))
                if (chHdr.channel == Channel.CONTROL && chHdr.msgType == ControlMsg.PAIR_RESULT) {
                    val status = chFrame.getOrNull(ProtocolConstants.HEADER_SIZE)?.toInt() ?: 1
                    val msg = when (status) {
                        3 -> "Pairing window closed — click New PIN on host"
                        4 -> "Too many attempts — wait 30s and retry"
                        5 -> "Host full — P2–P4 multiplayer requires GamePad Pro"
                        else -> "PIN expired or rejected — click New PIN on host"
                    }
                    error(msg)
                }
                require(chHdr.channel == Channel.CONTROL && chHdr.msgType == ControlMsg.PAIR_CHALLENGE) {
                    "Unexpected challenge frame"
                }
                val chPayloadLen = chFrame.size - ProtocolConstants.HEADER_SIZE
                require(chPayloadLen == 81) { "Invalid PAIR_CHALLENGE size" }
                val hostNonce = chFrame.copyOfRange(ProtocolConstants.HEADER_SIZE, ProtocolConstants.HEADER_SIZE + 16)
                val pB = chFrame.copyOfRange(ProtocolConstants.HEADER_SIZE + 16, ProtocolConstants.HEADER_SIZE + 81)

                val spakeRes = CryptoEngine.spake2ClientCompute(w, start.x, start.pA, pB)
                w.fill(0)
                start.x.fill(0)

                // 3. PAIR_VERIFY: deviceId(16) || cA(32)
                val verPayload = ByteBuffer.allocate(48)
                    .put(deviceId)
                    .put(spakeRes.clientMac)
                    .array()
                sendTcpFrame(out, ControlMsg.PAIR_VERIFY, 1L, verPayload)

                // 4. PAIR_RESULT: status(1) || [hostId(16) || cB(32)]
                val resFrame = readTcpFrame(inp)
                val resHdr = PacketHeader.readFrom(ByteBuffer.wrap(resFrame))
                require(resHdr.channel == Channel.CONTROL && resHdr.msgType == ControlMsg.PAIR_RESULT) {
                    "Unexpected result frame"
                }
                val resPayload = resFrame.copyOfRange(ProtocolConstants.HEADER_SIZE, resFrame.size)
                if (resPayload.isNotEmpty() && resPayload[0] == 5.toByte()) {
                    error("Host full — P2–P4 multiplayer requires GamePad Pro")
                }
                require(resPayload.isNotEmpty() && resPayload[0] == 0.toByte()) {
                    "Pairing rejected by host (wrong PIN/QR or locked out)"
                }
                require(resPayload.size == 49) { "Malformed PAIR_RESULT" }
                val hostId = resPayload.copyOfRange(1, 17)
                val hostMac = resPayload.copyOfRange(17, 49)
                require(CryptoEngine.constantTimeEquals(hostMac, spakeRes.expectedHostMac)) {
                    "Host pairing confirmation MAC mismatch"
                }

                val rootPsk = CryptoEngine.deriveRootPsk(spakeRes.ke, clientNonce, hostNonce, deviceId)
                spakeRes.ke.fill(0)
                sessionKeys = CryptoEngine.deriveDirectionalKeys(rootPsk, clientNonce, hostNonce)
                resolvedPeer = sock.inetAddress

                val hostRecord = TrustedHost(
                    id = bytesToHex(hostId),
                    name = hostName,
                    address = address,
                    port = port,
                    deviceIdHex = bytesToHex(deviceId),
                    rootPskBase64 = Base64.encodeToString(rootPsk, Base64.NO_WRAP)
                )
                rootPsk.fill(0)
                hostRecord
            }
            val peer = requireNotNull(resolvedPeer)
            startActiveUdpSession(
                peer, port, requireNotNull(sessionKeys),
                if (peer.isLoopbackAddress) TransportType.USB_ADB else TransportType.WIFI
            )
            trusted
        }
    }

    suspend fun reconnectAndStartSession(
        host: DiscoveredHost,
        trusted: TrustedHost
    ): Result<Unit> = withContext(Dispatchers.IO) {
        runCatching {
            val deviceId = CryptoEngine.hexToBytes(trusted.deviceIdHex)
            require(deviceId.size == 16) { "Corrupt stored deviceId" }
            val rootPsk = Base64.decode(trusted.rootPskBase64, Base64.NO_WRAP)
            require(rootPsk.size == 32) { "Corrupt stored root key" }

            try {
                val clientNonce = CryptoEngine.randomBytes(16)
                val nameBytes = deviceNameBytes()

                Socket().use { sock ->
                    sock.soTimeout = HANDSHAKE_TIMEOUT_MS
                    sock.connect(InetSocketAddress(host.address, host.port), HANDSHAKE_TIMEOUT_MS)
                    val out = DataOutputStream(sock.getOutputStream())
                    val inp = DataInputStream(sock.getInputStream())

                    // 1. SESSION_HELLO: deviceId(16) || clientNonce(16) || nameLen(2) || name
                    val helloPayload = ByteBuffer.allocate(16 + 16 + 2 + nameBytes.size)
                        .order(ByteOrder.BIG_ENDIAN)
                        .put(deviceId)
                        .put(clientNonce)
                        .putShort(nameBytes.size.toShort())
                        .put(nameBytes)
                        .array()
                    sendTcpFrame(out, ControlMsg.SESSION_HELLO, 0L, helloPayload)

                    // 2. SESSION_CHALLENGE: hostNonce(16) || HMAC(root_psk, "gamepad-v2-reauth-host" || devId || cNonce || hNonce)
                    val chFrame = readTcpFrame(inp)
                    val chHdr = PacketHeader.readFrom(ByteBuffer.wrap(chFrame))
                    if (chHdr.msgType == ControlMsg.PAIR_RESULT) {
                        error("Host revoked trust for this device. Please re-pair.")
                    }
                    require(chHdr.channel == Channel.CONTROL && chHdr.msgType == ControlMsg.SESSION_CHALLENGE) {
                        "Unexpected re-auth challenge"
                    }
                    require(chFrame.size == ProtocolConstants.HEADER_SIZE + 48) { "Malformed SESSION_CHALLENGE" }
                    val hostNonce = chFrame.copyOfRange(ProtocolConstants.HEADER_SIZE, ProtocolConstants.HEADER_SIZE + 16)
                    val hostMac = chFrame.copyOfRange(ProtocolConstants.HEADER_SIZE + 16, ProtocolConstants.HEADER_SIZE + 48)
                    val expectedHostMac = CryptoEngine.hmacSha256(
                        rootPsk,
                        "gamepad-v2-reauth-host".toByteArray(Charsets.UTF_8),
                        deviceId,
                        clientNonce,
                        hostNonce
                    )
                    require(CryptoEngine.constantTimeEquals(hostMac, expectedHostMac)) {
                        "Host re-auth MAC mismatch"
                    }

                    // 3. SESSION_FINISH
                    val clientFinishMac = CryptoEngine.hmacSha256(
                        rootPsk,
                        "gamepad-v2-reauth-client".toByteArray(Charsets.UTF_8),
                        deviceId,
                        clientNonce,
                        hostNonce
                    )
                    sendTcpFrame(out, ControlMsg.SESSION_FINISH, 1L, clientFinishMac)

                    // 4. PAIR_RESULT
                    val resFrame = readTcpFrame(inp)
                    val resHdr = PacketHeader.readFrom(ByteBuffer.wrap(resFrame))
                    require(resHdr.channel == Channel.CONTROL && resHdr.msgType == ControlMsg.PAIR_RESULT) {
                        "Expected PAIR_RESULT ack"
                    }
                    val resPayload = resFrame.copyOfRange(ProtocolConstants.HEADER_SIZE, resFrame.size)
                    if (resPayload.isNotEmpty() && resPayload[0] == 5.toByte()) {
                        error("Host full — P2–P4 multiplayer requires GamePad Pro")
                    }
                    require(resPayload.size == 49 && resPayload[0] == 0.toByte()) {
                        "Session re-auth rejected by host"
                    }
                    val hostIdHex = bytesToHex(resPayload.copyOfRange(1, 17))
                    require(hostIdHex == trusted.id) { "Host identity mismatch; re-pair required" }
                    val ackMac = resPayload.copyOfRange(17, 49)
                    val expectedAck = CryptoEngine.hmacSha256(
                        rootPsk,
                        "gamepad-v2-reauth-ack".toByteArray(Charsets.UTF_8),
                        clientNonce,
                        hostNonce
                    )
                    require(CryptoEngine.constantTimeEquals(ackMac, expectedAck)) {
                        "Host re-auth ack mismatch"
                    }

                    val keys = CryptoEngine.deriveDirectionalKeys(rootPsk, clientNonce, hostNonce)
                    startActiveUdpSession(sock.inetAddress, host.port, keys, host.transport)
                }
            } finally {
                rootPsk.fill(0)
            }
        }
    }

    @Synchronized
    private fun startActiveUdpSession(
        address: InetAddress,
        port: Int,
        keys: DirectionalKeys,
        transport: TransportType
    ) {
        stopSession(sendNotice = false)
        val gen = generation.incrementAndGet()
        peerAddress = address
        peerPort = port
        activeTransport = transport
        lastPongAtMs = System.currentTimeMillis()
        c2hKey = keys.c2hKey
        h2cKey = keys.h2cKey
        txSeq.set(0L)
        rxReplay.reset()
        txQueue.clear()

        if (address.isLoopbackAddress) {
            val tcpSock = Socket().apply {
                tcpNoDelay = true
                connect(InetSocketAddress(address, port), 5_000)
                soTimeout = 0
            }
            usbTcpSocket = tcpSock
            val outStream = DataOutputStream(tcpSock.getOutputStream())
            usbTcpOut = outStream
            val inStream = DataInputStream(tcpSock.getInputStream())

            txJob = scope.launch {
                while (isActive && generation.get() == gen) {
                    val item = runCatching { txQueue.poll(150L, java.util.concurrent.TimeUnit.MILLISECONDS) }.getOrNull()
                        ?: continue
                    val frame = item.first
                    // Same 4-byte BE length-prefixed framing as the handshake
                    // and both hosts. Synchronized so a disconnect notice
                    // written from stopSession cannot interleave mid-frame.
                    val ok = runCatching {
                        synchronized(outStream) { TcpFrameFraming.writeFrame(outStream, frame) }
                    }.isSuccess
                    if (!ok && isActive && generation.get() == gen) {
                        onHostDisconnected?.invoke("USB connection closed")
                        break
                    }
                }
            }

            rxJob = scope.launch {
                while (isActive && generation.get() == gen) {
                    val ok = runCatching {
                        val frame = TcpFrameFraming.readFrame(inStream)
                        handleIncomingUdp(gen, frame, frame.size)
                    }.isSuccess
                    if (!ok) {
                        if (isActive && generation.get() == gen) {
                            // Oversized/invalid length or EOF: the stream
                            // cannot be resynced, so close it outright.
                            runCatching { tcpSock.close() }
                            onHostDisconnected?.invoke("USB connection closed")
                        }
                        break
                    }
                }
            }
        } else {
            val sock = DatagramSocket().apply {
                soTimeout = 0
                trafficClass = 0x10 // IPTOS_LOWDELAY
            }
            udpSocket = sock

            txJob = scope.launch {
                val txPkt = DatagramPacket(ByteArray(0), 0)
                while (isActive && generation.get() == gen) {
                    val item = runCatching { txQueue.poll(150L, java.util.concurrent.TimeUnit.MILLISECONDS) }.getOrNull()
                        ?: continue
                    val frame = item.first
                    val addr = peerAddress ?: continue
                    txPkt.setData(frame, 0, frame.size)
                    txPkt.address = addr
                    txPkt.port = peerPort
                    runCatching { sock.send(txPkt) }
                }
            }

            rxJob = scope.launch {
                val buf = ByteArray(UDP_RX_BUF_BYTES)
                val pkt = DatagramPacket(buf, buf.size)
                while (isActive && generation.get() == gen) {
                    runCatching {
                        sock.receive(pkt)
                        if (pkt.address == peerAddress && pkt.port == peerPort) {
                            handleIncomingUdp(gen, pkt.data, pkt.length)
                        }
                    }.onFailure {
                        if (!isActive || generation.get() != gen) return@launch
                    }
                }
            }
        }

        clockJob = scope.launch {
            sendVersionInfo()
            sendCurrentEntitlement()
            while (isActive && generation.get() == gen) {
                sendClockSyncPing()
                delay(2000L)
                if (activeTransport != TransportType.WIFI &&
                    generation.get() == gen &&
                    System.currentTimeMillis() - lastPongAtMs > USB_PONG_TIMEOUT_MS
                ) {
                    stopSession(sendNotice = false)
                    onHostDisconnected?.invoke("USB connection closed")
                    break
                }
            }
        }
    }

    fun sendVersionInfo() {
        val ver = localAppVersion.trim().take(24)
        if (ver.isEmpty()) return
        val verBytes = ver.toByteArray(Charsets.UTF_8)
        val nowUs = System.nanoTime() / 1000L
        val seq = txSeq.incrementAndGet()
        val raw = ByteBuffer.allocate(ProtocolConstants.HEADER_SIZE + verBytes.size)
        PacketHeader(Channel.CONTROL, ControlMsg.VERSION_INFO, 0, seq, nowUs, verBytes.size).writeTo(raw)
        raw.put(verBytes)
        enqueueProtected(raw.array(), Channel.CONTROL, ControlMsg.VERSION_INFO, seq, nowUs, highPriority = false)
    }

    /** Presents the lease from [entitlementProvider], or clears host entitlement when none is active. */
    fun sendCurrentEntitlement() {
        val pair = entitlementProvider?.invoke()
        if (pair != null) {
            sendEntitlement(pair.first, pair.second)
        } else {
            clearEntitlement()
        }
    }

    /** Sends an empty ENTITLEMENT control frame to revoke peer Pro status on the connected host. */
    fun clearEntitlement() {
        val nowUs = System.nanoTime() / 1000L
        val seq = txSeq.incrementAndGet()
        val raw = ByteBuffer.allocate(ProtocolConstants.HEADER_SIZE)
        PacketHeader(Channel.CONTROL, ControlMsg.ENTITLEMENT, 0, seq, nowUs, 0).writeTo(raw)
        enqueueProtected(raw.array(), Channel.CONTROL, ControlMsg.ENTITLEMENT, seq, nowUs, highPriority = false)
    }

    /**
     * Sends ENTITLEMENT on the encrypted control channel: the lease body and
     * its signature as UTF-8, separated by a single newline. Payloads over
     * the protocol cap are dropped rather than truncated.
     */
    fun sendEntitlement(lease: String, sig: String) {
        if (lease.isBlank() || sig.isBlank()) return
        if (lease.contains('\n') || lease.contains('\r') ||
            sig.contains('\n') || sig.contains('\r')
        ) return
        val payload = "$lease\n$sig".toByteArray(Charsets.UTF_8)
        if (payload.size > ProtocolConstants.MAX_ENTITLEMENT_PAYLOAD_BYTES) return
        val nowUs = System.nanoTime() / 1000L
        val seq = txSeq.incrementAndGet()
        val raw = ByteBuffer.allocate(ProtocolConstants.HEADER_SIZE + payload.size)
        PacketHeader(Channel.CONTROL, ControlMsg.ENTITLEMENT, 0, seq, nowUs, payload.size).writeTo(raw)
        raw.put(payload)
        enqueueProtected(raw.array(), Channel.CONTROL, ControlMsg.ENTITLEMENT, seq, nowUs, highPriority = false)
    }

    @Synchronized
    fun stopSession(sendNotice: Boolean = false) {
        if (sendNotice) {
            sendDisconnectNotice()
        }
        generation.incrementAndGet()
        txJob?.cancel()
        rxJob?.cancel()
        clockJob?.cancel()
        txJob = null
        rxJob = null
        clockJob = null
        txQueue.clear()
        runCatching { udpSocket?.close() }
        udpSocket = null
        runCatching { usbTcpSocket?.close() }
        usbTcpSocket = null
        usbTcpOut = null
        c2hKey = null
        h2cKey = null
        peerAddress = null
        rxReplay.reset()
        txSeq.set(0L)
    }

    fun sendGamepad(state: GamepadState) {
        if (c2hKey == null) return
        val nowUs = System.nanoTime() / 1000L
        val seq = txSeq.incrementAndGet()
        val raw = inputSerializer.serializeGamepadBytes(state, seq, nowUs)
        enqueueProtected(raw, Channel.INPUT, InputMsg.GAMEPAD_STATE, seq, nowUs, highPriority = true)
    }

    fun sendNdsTouch(touch: TouchEventPayload) {
        val nowUs = System.nanoTime() / 1000L
        val seq = txSeq.incrementAndGet()
        val raw = ByteBuffer.allocate(ProtocolConstants.HEADER_SIZE + TouchEventPayload.SIZE)
        PacketHeader(Channel.INPUT, InputMsg.TOUCH_EVENT, 0, seq, nowUs, TouchEventPayload.SIZE).writeTo(raw)
        touch.writeTo(raw)
        enqueueProtected(raw.array(), Channel.INPUT, InputMsg.TOUCH_EVENT, seq, nowUs, highPriority = false)
    }

    fun sendMouse(mouse: MouseEventPayload) {
        val nowUs = System.nanoTime() / 1000L
        val seq = txSeq.incrementAndGet()
        val raw = ByteBuffer.allocate(ProtocolConstants.HEADER_SIZE + MouseEventPayload.SIZE)
        PacketHeader(Channel.INPUT, InputMsg.MOUSE_EVENT, 0, seq, nowUs, MouseEventPayload.SIZE).writeTo(raw)
        mouse.writeTo(raw)
        enqueueProtected(raw.array(), Channel.INPUT, InputMsg.MOUSE_EVENT, seq, nowUs, highPriority = false)
    }

    fun sendClipboard(text: String) {
        val utf8 = text.toByteArray(Charsets.UTF_8)
        if (utf8.size > MAX_CLIPBOARD_BYTES) return
        val nowUs = System.nanoTime() / 1000L
        val seq = txSeq.incrementAndGet()
        val raw = ByteBuffer.allocate(ProtocolConstants.HEADER_SIZE + utf8.size)
        PacketHeader(Channel.CONTROL, ControlMsg.CLIPBOARD_SYNC, 0, seq, nowUs, utf8.size).writeTo(raw)
        raw.put(utf8)
        enqueueProtected(raw.array(), Channel.CONTROL, ControlMsg.CLIPBOARD_SYNC, seq, nowUs, highPriority = false)
    }

    private fun sendDisconnectNotice() {
        val key = c2hKey ?: return
        val nowUs = System.nanoTime() / 1000L
        val seq = txSeq.incrementAndGet()
        val hdr = PacketHeader(Channel.CONTROL, ControlMsg.DISCONNECT, ProtocolConstants.FLAG_ENCRYPTED, seq, nowUs, 0)
        val hdrBytes = hdr.toBytes()
        val nonce = CryptoEngine.buildNonce(CryptoEngine.DIRECTION_PHONE_TO_HOST, seq)
        val sealed = CryptoEngine.encrypt(key, nonce, ByteArray(0), hdrBytes)
        val wire = hdrBytes + sealed
        val sock = udpSocket
        val addr = peerAddress
        val usbOut = usbTcpOut
        when {
            sock != null && addr != null ->
                runCatching { sock.send(DatagramPacket(wire, wire.size, addr, peerPort)) }
            // USB (ADB loopback) sessions have no UDP socket; send the same
            // sealed DISCONNECT as a framed TCP packet before close.
            usbOut != null ->
                runCatching { synchronized(usbOut) { TcpFrameFraming.writeFrame(usbOut, wire) } }
        }
    }

    private fun sendClockSyncPing() {
        val t1 = System.nanoTime() / 1000L
        val seq = txSeq.incrementAndGet()
        val raw = ByteBuffer.allocate(ProtocolConstants.HEADER_SIZE + 8)
        PacketHeader(Channel.CONTROL, ControlMsg.CLOCK_SYNC_PING, 0, seq, t1, 8).writeTo(raw)
        raw.putLong(t1)
        enqueueProtected(raw.array(), Channel.CONTROL, ControlMsg.CLOCK_SYNC_PING, seq, t1, highPriority = true)
    }

    @Synchronized
    private fun enqueueProtected(
        rawPacket: ByteArray,
        channel: Channel,
        msgType: Byte,
        seq: Long,
        ts: Long,
        highPriority: Boolean
    ) {
        val key = c2hKey ?: return // Fail closed: never send plaintext over UDP
        val pt = rawPacket.copyOfRange(ProtocolConstants.HEADER_SIZE, rawPacket.size)
        val hdr = PacketHeader(channel, msgType, ProtocolConstants.FLAG_ENCRYPTED, seq, ts, pt.size)
        val hdrBytes = hdr.toBytes()
        val nonce = CryptoEngine.buildNonce(CryptoEngine.DIRECTION_PHONE_TO_HOST, seq)
        val sealed = CryptoEngine.encrypt(key, nonce, pt, hdrBytes)
        val out = hdrBytes + sealed

        if (!txQueue.offer(out to highPriority)) {
            if (highPriority) {
                txQueue.poll()
                txQueue.offer(out to true)
            }
        }
    }

    private fun handleIncomingUdp(gen: Long, data: ByteArray, length: Int) {
        if (generation.get() != gen || length < ProtocolConstants.HEADER_SIZE + ProtocolConstants.AEAD_TAG_SIZE) return
        val key = h2cKey ?: return // Fail closed

        val hdr = runCatching {
            PacketHeader.readFrom(ByteBuffer.wrap(data, 0, ProtocolConstants.HEADER_SIZE))
        }.getOrNull() ?: return

        val isEncrypted = (hdr.flags.toInt() and ProtocolConstants.FLAG_ENCRYPTED.toInt()) != 0
        if (!isEncrypted) return

        val aad = data.copyOfRange(0, ProtocolConstants.HEADER_SIZE)
        val body = data.copyOfRange(ProtocolConstants.HEADER_SIZE, length)
        val nonce = CryptoEngine.buildNonce(CryptoEngine.DIRECTION_HOST_TO_PHONE, hdr.sequence)
        val payload = runCatching { CryptoEngine.decrypt(key, nonce, body, aad) }.getOrNull() ?: return
        if (payload.size != hdr.payloadLen) return
        if (!rxReplay.accept(hdr.sequence)) return

        when (hdr.channel) {
            Channel.CONTROL -> when (hdr.msgType) {
                ControlMsg.DISCONNECT -> {
                    stopSession(sendNotice = false)
                    onHostDisconnected?.invoke("Host ended the session")
                }
                ControlMsg.CLOCK_SYNC_PONG -> if (payload.size >= ClockSyncPong.SIZE) {
                    val t4 = System.nanoTime() / 1000L
                    val pong = ClockSyncPong.readFrom(ByteBuffer.wrap(payload))
                    val rttUs = pong.computeRttUs(t4).coerceAtLeast(0L)
                    lastPongAtMs = System.currentTimeMillis()
                    latencyTracker.recordRtt(activeTransport, rttUs / 1000f)
                }
                ControlMsg.VERSION_INFO -> if (payload.isNotEmpty() && payload.size <= 32) {
                    val peerVer = String(payload, Charsets.UTF_8).trim()
                    if (peerVer.isNotEmpty()) {
                        onHostVersionReceived?.invoke(peerVer)
                    }
                }
            }
            Channel.INPUT -> {}
        }
    }

    private fun sendTcpFrame(out: DataOutputStream, msgType: Byte, seq: Long, payload: ByteArray) {
        val hdr = PacketHeader(
            channel = Channel.CONTROL,
            msgType = msgType,
            flags = 0,
            sequence = seq,
            timestampUs = System.nanoTime() / 1000L,
            payloadLen = payload.size
        )
        val totalLen = ProtocolConstants.HEADER_SIZE + payload.size
        out.writeInt(totalLen)
        out.write(hdr.toBytes())
        out.write(payload)
        out.flush()
    }

    private fun readTcpFrame(inp: DataInputStream): ByteArray = TcpFrameFraming.readFrame(inp)

    private fun deviceNameBytes(): ByteArray {
        val raw = "${Build.MANUFACTURER} ${Build.MODEL}".trim().ifEmpty { "Android Device" }
        val bytes = raw.toByteArray(Charsets.UTF_8)
        return if (bytes.size <= MAX_DEVICE_NAME_BYTES) bytes else bytes.copyOf(MAX_DEVICE_NAME_BYTES)
    }

    private fun bytesToHex(bytes: ByteArray): String =
        bytes.joinToString("") { "%02x".format(it) }
}
