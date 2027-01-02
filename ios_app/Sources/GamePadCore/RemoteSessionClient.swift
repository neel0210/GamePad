import CryptoKit
import Foundation
import Network

public enum SessionError: LocalizedError, Sendable {
    case invalidAddress
    case timeout
    case rejected(String)
    case cryptoFailure(String)
    case disconnected(String)

    public var errorDescription: String? {
        switch self {
        case .invalidAddress: return "Invalid host address or port"
        case .timeout: return "Connection timed out"
        case .rejected(let msg): return msg
        case .cryptoFailure(let msg): return "Security error: \(msg)"
        case .disconnected(let msg): return msg
        }
    }
}

/// Manages TCP SPAKE2/reauth handshake + encrypted ChaCha20-Poly1305 UDP data plane.
public final class RemoteSessionClient: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.gamepad.remote.session", qos: .userInteractive)
    private var udpConn: NWConnection?
    private var kC2H: SymmetricKey?
    private var kH2C: SymmetricKey?
    private var sendSeq: UInt64 = 1
    private var replayWindow = ReplayWindow()
    private var pingTimer: DispatchSourceTimer?
    private var lastPongUptime: UInt64 = 0
    private var active = false

    private static let handshakeTimeoutSeconds: Double = 8.0
    private static let bonjourIPv4PreferenceTimeoutSeconds: Double = 3.0
    private static let udpReadyTimeoutSeconds: Double = 5.0
    private static let deadPeerTimeoutUs: UInt64 = 10_000_000 // 10s without pong

    public var onRttUpdated: ((Int) -> Void)?
    public var onClipboardReceived: ((String) -> Void)?
    public var onDisconnected: ((String) -> Void)?
    public var onPeerVersionReceived: ((String) -> Void)?
    public var onHostAliveChanged: ((Bool) -> Void)?

    public init() {}

    /// Initial pairing over TCP using either 6-digit PIN (`authMode=0x00`) or 16-byte QR secret (`authMode=0x01`).
    public func pair(
        host: String,
        port: Int,
        deviceName: String,
        secret: Data,
        authMode: UInt8,
        deviceId: Data,
        endpoint: NWEndpoint? = nil
    ) async throws -> TrustedHostRecord {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        Self.debugLog("pair() host='\(trimmedHost)' port=\(port) endpoint=\(String(describing: endpoint))")
        let (tcp, liveHost, livePort) = try await openTcp(host: trimmedHost, port: port, endpoint: endpoint)
        defer { tcp.cancel() }
        Self.debugLog("pair() TCP ready liveHost=\(liveHost) livePort=\(livePort)")

        let clientNonce = CryptoEngine.randomBytes(16)
        let w = CryptoEngine.deriveSpake2W(secret: secret, authMode: authMode)
        let (x, pA) = try CryptoEngine.spake2ClientStart(w: w)

        let nameBytes = Data(deviceName.utf8.prefix(48))
        var req = Data()
        req.append(authMode)
        req.append(clientNonce)
        req.append(pA)
        req.appendBigEndian(UInt16(nameBytes.count))
        req.append(nameBytes)

        try await sendTcpFrame(tcp, channel: .control, msgType: ControlMsg.pairRequest, payload: req)
        let (chHeader, chPayload) = try await receiveTcpFrame(tcp)
        if chHeader.msgType == ControlMsg.pairResult {
            throw SessionError.rejected(Self.pairStatusMessage(chPayload.first))
        }
        guard chHeader.msgType == ControlMsg.pairChallenge, chPayload.count >= 81 else {
            throw SessionError.rejected("Host closed pairing or rejected request")
        }

        let hostNonce = Data(chPayload.prefix(16))
        let pB = Data(chPayload[16..<81])
        let (ke, cA, expectedCB) = try CryptoEngine.spake2ClientCompute(w: w, x: x, pA: pA, pB: pB)

        var verify = Data()
        verify.append(deviceId)
        verify.append(cA)
        try await sendTcpFrame(tcp, channel: .control, msgType: ControlMsg.pairVerify, payload: verify)

        let (resHeader, resPayload) = try await receiveTcpFrame(tcp)
        guard resHeader.msgType == ControlMsg.pairResult, !resPayload.isEmpty else {
            throw SessionError.rejected("Unexpected pairing response")
        }
        guard resPayload[0] == 0x00, resPayload.count >= 49 else {
            throw SessionError.rejected(Self.pairStatusMessage(resPayload[0]))
        }

        let hostId = Data(resPayload[1..<17])
        let serverCB = Data(resPayload[17..<49])
        guard CryptoEngine.constantTimeEqual(serverCB, expectedCB) else {
            throw SessionError.cryptoFailure("Host confirmation MAC mismatch")
        }

        let rootPsk = CryptoEngine.deriveRootPsk(
            ke: ke,
            clientNonce: clientNonce,
            hostNonce: hostNonce,
            deviceId: deviceId
        )
        let keys = CryptoEngine.deriveDirectionalKeys(
            rootPsk: rootPsk,
            clientNonce: clientNonce,
            hostNonce: hostNonce
        )
        let resolvedAddress = HostDiscovery.cleanHostString("\(liveHost)")
        let savedAddress = resolvedAddress.isEmpty ? trimmedHost : resolvedAddress
        let savedPort = Int(livePort.rawValue)
        let pskData = rootPsk.withUnsafeBytes { Data($0) }
        let record = TrustedHostRecord(
            hostIdHex: hostId.hexEncodedString(),
            name: savedAddress,
            lastAddress: savedAddress,
            port: savedPort,
            rootPskBase64: pskData.base64EncodedString(),
            lastConnected: Date()
        )
        try await startUdpSession(nwHost: liveHost, nwPort: livePort, displayLabel: "\(savedAddress):\(savedPort)", kC2H: keys.kC2H, kH2C: keys.kH2C)
        Self.debugLog("pair() complete UDP started for \(savedAddress):\(savedPort)")
        return record
    }

    /// Reconnect to an already-trusted host using `MSG_SESSION_HELLO`.
    public func reconnect(
        record: TrustedHostRecord,
        deviceId: Data,
        deviceName: String,
        endpoint: NWEndpoint? = nil
    ) async throws {
        guard let pskData = record.rootPskData else {
            throw SessionError.cryptoFailure("Missing stored host key")
        }
        let trimmedHost = record.lastAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        Self.debugLog("reconnect() host='\(trimmedHost)' port=\(record.port) endpoint=\(String(describing: endpoint))")
        let rootPsk = SymmetricKey(data: pskData)
        let (tcp, liveHost, livePort) = try await openTcp(host: trimmedHost, port: record.port, endpoint: endpoint)
        defer { tcp.cancel() }
        Self.debugLog("reconnect() TCP ready liveHost=\(liveHost) livePort=\(livePort)")

        let clientNonce = CryptoEngine.randomBytes(16)
        let nameBytes = Data(deviceName.utf8.prefix(48))
        var hello = Data()
        hello.append(deviceId)
        hello.append(clientNonce)
        hello.appendBigEndian(UInt16(nameBytes.count))
        hello.append(nameBytes)

        try await sendTcpFrame(tcp, channel: .control, msgType: ControlMsg.sessionHello, payload: hello)
        let (chHeader, chPayload) = try await receiveTcpFrame(tcp)
        if chHeader.msgType == ControlMsg.pairResult {
            throw SessionError.rejected(Self.reconnectStatusMessage(chPayload.first))
        }
        guard chHeader.msgType == ControlMsg.sessionChallenge, chPayload.count >= 48 else {
            throw SessionError.rejected("Host rejected session resume")
        }

        let hostNonce = Data(chPayload.prefix(16))
        let hostProof = Data(chPayload[16..<48])
        let expectedHost = CryptoEngine.hmacSha256(
            key: rootPsk,
            label: "gamepad-v2-reauth-host",
            parts: [deviceId, clientNonce, hostNonce]
        )
        guard CryptoEngine.constantTimeEqual(hostProof, expectedHost) else {
            throw SessionError.cryptoFailure("Host authentication failed")
        }

        let clientProof = CryptoEngine.hmacSha256(
            key: rootPsk,
            label: "gamepad-v2-reauth-client",
            parts: [deviceId, clientNonce, hostNonce]
        )
        try await sendTcpFrame(tcp, channel: .control, msgType: ControlMsg.sessionFinish, payload: clientProof)

        let (resHeader, resPayload) = try await receiveTcpFrame(tcp)
        guard resHeader.msgType == ControlMsg.pairResult, resPayload.first == 0x00, resPayload.count >= 49 else {
            throw SessionError.rejected(Self.reconnectStatusMessage(resPayload.first))
        }
        let serverAck = Data(resPayload[17..<49])
        let expectedAck = CryptoEngine.hmacSha256(
            key: rootPsk,
            label: "gamepad-v2-reauth-ack",
            parts: [clientNonce, hostNonce]
        )
        guard CryptoEngine.constantTimeEqual(serverAck, expectedAck) else {
            throw SessionError.cryptoFailure("Host ack MAC mismatch")
        }

        let keys = CryptoEngine.deriveDirectionalKeys(
            rootPsk: rootPsk,
            clientNonce: clientNonce,
            hostNonce: hostNonce
        )
        let resolvedAddress = HostDiscovery.cleanHostString("\(liveHost)")
        let label = "\(resolvedAddress.isEmpty ? trimmedHost : resolvedAddress):\(livePort.rawValue)"
        try await startUdpSession(nwHost: liveHost, nwPort: livePort, displayLabel: label, kC2H: keys.kC2H, kH2C: keys.kH2C)
        Self.debugLog("reconnect() complete UDP started for \(label)")
    }

    public func sendGamepadState(_ state: GamepadState) {
        enqueueProtected(channel: .input, msgType: InputMsg.gamepadState, payload: state.encode())
    }

    public func sendTouchEvent(_ payload: TouchEventPayload) {
        enqueueProtected(channel: .input, msgType: InputMsg.touchEvent, payload: payload.encode())
    }

    public func sendMouseEvent(_ payload: MouseEventPayload) {
        enqueueProtected(channel: .input, msgType: InputMsg.mouseEvent, payload: payload.encode())
    }

    public func sendVersionInfo(version: String, isPro: Bool = false, lease: SignedLease? = nil) {
        _ = isPro
        enqueueProtected(channel: .control, msgType: ControlMsg.versionInfo, payload: Data(version.utf8.prefix(32)))
        // Peer entitlement is established solely via the Ed25519-signed lease.
        if let lease {
            sendEntitlement(lease)
        }
    }

    /// Presents the signed lease to the host, or clears a prior lease
    /// when passed nil (empty payload). Oversized payloads are dropped.
    public func sendEntitlement(_ lease: SignedLease?) {
        guard let lease else {
            enqueueProtected(channel: .control, msgType: ControlMsg.entitlement, payload: Data())
            return
        }
        let payload = Data((lease.body + "\n" + lease.sigHex).utf8)
        guard payload.count <= ProtocolConstants.maxEntitlementPayloadBytes else { return }
        enqueueProtected(channel: .control, msgType: ControlMsg.entitlement, payload: payload)
    }

    public func sendClipboard(_ text: String) {
        let data = Data(text.utf8.prefix(4096))
        enqueueProtected(channel: .control, msgType: ControlMsg.clipboardSync, payload: data)
    }

    public func disconnect() {
        queue.async { [weak self] in
            guard let self else { return }
            if self.active {
                self.sendProtectedOnQueue(channel: .control, msgType: ControlMsg.disconnect, payload: Data())
            }
            self.teardownOnQueue()
        }
    }

    /// Opens a TCP connection using Bonjour `NWEndpoint.service` when available (preferring IPv4 first
    /// for universal UDP compatibility, then falling back to dual-stack/AWDL), or direct `host:port`.
    private func openTcp(
        host: String,
        port: Int,
        endpoint: NWEndpoint?
    ) async throws -> (NWConnection, NWEndpoint.Host, NWEndpoint.Port) {
        if let serviceEndpoint = endpoint {
            // 1) Try IPv4 over Bonjour first so legacy IPv4-only hosts work seamlessly.
            do {
                let conn = try await connectTcpEndpoint(
                    serviceEndpoint,
                    displayLabel: host.isEmpty ? "\(serviceEndpoint)" : "\(host):\(port)",
                    preferIPv4: true,
                    timeoutSeconds: Self.bonjourIPv4PreferenceTimeoutSeconds
                )
                return extractLiveEndpoint(from: conn, fallbackHost: host, fallbackPort: port)
            } catch {
                Self.debugLog("openTcp bonjour IPv4 failed: \(error.localizedDescription)")
                // Fail fast on Local Network denial; otherwise fall back to dual-stack (IPv6 + AWDL).
                if case SessionError.disconnected(let msg) = error,
                   msg.localizedCaseInsensitiveContains("Local Network") {
                    throw error
                }
            }

            // 2) Dual-stack Bonjour (IPv6 + AWDL peer-to-peer) — works even across AP-isolated Wi-Fi.
            do {
                let conn = try await connectTcpEndpoint(
                    serviceEndpoint,
                    displayLabel: host.isEmpty ? "\(serviceEndpoint)" : "\(host):\(port)",
                    preferIPv4: false,
                    timeoutSeconds: Self.handshakeTimeoutSeconds
                )
                return extractLiveEndpoint(from: conn, fallbackHost: host, fallbackPort: port)
            } catch {
                Self.debugLog("openTcp bonjour dual-stack failed: \(error.localizedDescription)")
                if trimmedValid(host: host, port: port) {
                    // 3) Final fallback to explicit IP:port if provided.
                    let conn = try await connectTcpHost(host: host, port: port)
                    return extractLiveEndpoint(from: conn, fallbackHost: host, fallbackPort: port)
                }
                throw error
            }
        }

        let conn = try await connectTcpHost(host: host, port: port)
        return extractLiveEndpoint(from: conn, fallbackHost: host, fallbackPort: port)
    }

    private func trimmedValid(host: String, port: Int) -> Bool {
        !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (1...65535).contains(port)
    }

    private func extractLiveEndpoint(
        from conn: NWConnection,
        fallbackHost: String,
        fallbackPort: Int
    ) -> (NWConnection, NWEndpoint.Host, NWEndpoint.Port) {
        if let remote = conn.currentPath?.remoteEndpoint,
           case let .hostPort(liveHost, livePort) = remote {
            return (conn, liveHost, livePort)
        }
        let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: max(1, min(65535, fallbackPort))))
            ?? NWEndpoint.Port(rawValue: UInt16(ProtocolConstants.defaultHostPort))!
        return (conn, NWEndpoint.Host(fallbackHost), nwPort)
    }

    private func startUdpSession(
        nwHost: NWEndpoint.Host,
        nwPort: NWEndpoint.Port,
        displayLabel: String,
        kC2H: SymmetricKey,
        kH2C: SymmetricKey
    ) async throws {
        let udpParams = NWParameters.udp
        udpParams.allowLocalEndpointReuse = true
        udpParams.includePeerToPeer = true
        udpParams.serviceClass = .interactiveVideo

        let conn = NWConnection(host: nwHost, port: nwPort, using: udpParams)

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let state = ConnectGuard()

            let finish: @Sendable (Result<Void, Error>) -> Void = { result in
                guard state.claim() else { return }
                conn.pathUpdateHandler = nil
                if case .failure = result {
                    conn.cancel()
                }
                cont.resume(with: result)
            }

            conn.pathUpdateHandler = { path in
                Self.debugLog("UDP path=\(path.status) interfaces=\(path.availableInterfaces.map(\.name))")
                if Self.isLocalNetworkDenied(path: path) {
                    finish(.failure(SessionError.disconnected("Local Network permission denied — enable GamePad in iOS Settings")))
                }
            }

            conn.stateUpdateHandler = { nwState in
                Self.debugLog("UDP[\(displayLabel)] state=\(nwState)")
                switch nwState {
                case .ready:
                    finish(.success(()))
                case .waiting(let err):
                    if Self.isLocalNetworkPermissionError(err, path: conn.currentPath) {
                        finish(.failure(SessionError.disconnected("Local Network permission denied — enable GamePad in iOS Settings")))
                    } else {
                        state.setWaitingReason(Self.describeNetworkError(err, path: conn.currentPath))
                    }
                case .failed(let err):
                    finish(.failure(SessionError.disconnected(Self.describeNetworkError(err, path: conn.currentPath))))
                case .cancelled:
                    finish(.failure(SessionError.disconnected("UDP connection cancelled")))
                default:
                    break
                }
            }

            let work = DispatchWorkItem {
                if let reason = state.waitingReason() {
                    finish(.failure(SessionError.disconnected("UDP setup timed out for \(displayLabel) (\(reason))")))
                } else {
                    finish(.failure(SessionError.disconnected("UDP setup timed out for \(displayLabel)")))
                }
            }
            state.setTimeout(work)
            queue.asyncAfter(deadline: .now() + Self.udpReadyTimeoutSeconds, execute: work)
            conn.start(queue: queue)
        }

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            queue.async { [weak self] in
                guard let self else {
                    conn.cancel()
                    cont.resume()
                    return
                }
                self.teardownOnQueue()
                self.udpConn = conn
                self.kC2H = kC2H
                self.kH2C = kH2C
                self.sendSeq = 1
                self.replayWindow.reset()
                self.active = true
                self.lastPongUptime = Self.nowUs()

                conn.stateUpdateHandler = { [weak self] state in
                    guard let self, self.active, self.udpConn === conn else { return }
                    if case .failed(let err) = state {
                        let msg = Self.describeNetworkError(err, path: conn.currentPath)
                        self.teardownOnQueue()
                        self.onDisconnected?(msg)
                    }
                }

                self.startReceiveLoopOnQueue(conn)
                self.startPingTimerOnQueue()
                // Send immediate ping so host learns our UDP endpoint & RTT displays right away.
                self.sendClockPingOnQueue()
                cont.resume()
            }
        }
    }

    private func enqueueProtected(channel: Channel, msgType: UInt8, payload: Data) {
        queue.async { [weak self] in
            self?.sendProtectedOnQueue(channel: channel, msgType: msgType, payload: payload)
        }
    }

    private func sendProtectedOnQueue(channel: Channel, msgType: UInt8, payload: Data) {
        guard active, let conn = udpConn, let key = kC2H else { return }
        let seq = sendSeq
        sendSeq += 1
        let header = PacketHeader(
            channel: channel,
            msgType: msgType,
            flags: ProtocolConstants.flagEncrypted,
            sequence: seq,
            timestampUs: Self.nowUs(),
            payloadLen: UInt16(payload.count)
        )
        let headerBytes = header.encode()
        guard let nonce = try? CryptoEngine.buildNonce(direction: .phoneToHost, sequence: seq),
              let sealed = try? CryptoEngine.encrypt(key: key, nonce: nonce, plaintext: payload, aad: headerBytes) else {
            return
        }
        var packet = Data(capacity: headerBytes.count + sealed.count)
        packet.append(headerBytes)
        packet.append(sealed)
        conn.send(content: packet, completion: .contentProcessed { _ in })
    }

    private func sendClockPingOnQueue() {
        var payload = Data(capacity: 8)
        payload.appendBigEndian(Self.nowUs())
        sendProtectedOnQueue(channel: .control, msgType: ControlMsg.clockSyncPing, payload: payload)
    }

    private func startReceiveLoopOnQueue(_ conn: NWConnection) {
        conn.receiveMessage { [weak self] data, _, _, error in
            guard let self, self.active, self.udpConn === conn else { return }
            if let error {
                let msg = Self.describeNetworkError(error, path: conn.currentPath)
                self.teardownOnQueue()
                self.onDisconnected?(msg)
                return
            }
            if let data, data.count >= ProtocolConstants.headerSize + ProtocolConstants.aeadTagSize {
                self.handleIncomingPacketOnQueue(data)
            }
            self.startReceiveLoopOnQueue(conn)
        }
    }

    private func handleIncomingPacketOnQueue(_ data: Data) {
        guard let key = kH2C,
              let header = try? PacketHeader.decode(from: data),
              (header.flags & ProtocolConstants.flagEncrypted) != 0 else {
            return
        }
        let headerBytes = data.prefix(ProtocolConstants.headerSize)
        let ct = data.dropFirst(ProtocolConstants.headerSize)
        guard let nonce = try? CryptoEngine.buildNonce(direction: .hostToPhone, sequence: header.sequence),
              let plaintext = try? CryptoEngine.decrypt(key: key, nonce: nonce, ciphertextWithTag: Data(ct), aad: Data(headerBytes)),
              replayWindow.checkAndAccept(header.sequence) else {
            return
        }

        if header.channel == .control {
            switch header.msgType {
            case ControlMsg.clockSyncPong:
                if let pong = try? ClockSyncPong.decode(from: plaintext) {
                    let now = Self.nowUs()
                    lastPongUptime = now
                    onHostAliveChanged?(true)
                    if now >= pong.t1 {
                        let rttUs = now - pong.t1
                        let rttMs = Int(rttUs / 1000)
                        onRttUpdated?(rttMs)
                    }
                }
            case ControlMsg.clipboardSync:
                if let text = String(data: plaintext, encoding: .utf8) {
                    onClipboardReceived?(text)
                }
            case ControlMsg.versionInfo:
                if let ver = String(data: plaintext, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !ver.isEmpty {
                    onPeerVersionReceived?(ver)
                }
            case ControlMsg.disconnect:
                teardownOnQueue()
                onDisconnected?("Host ended session")
            default:
                break
            }
        }
    }

    private func startPingTimerOnQueue() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .seconds(2), repeating: .seconds(2), leeway: .milliseconds(100))
        timer.setEventHandler { [weak self] in
            guard let self, self.active else { return }
            let now = Self.nowUs()
            if now >= self.lastPongUptime && (now - self.lastPongUptime) > Self.deadPeerTimeoutUs {
                Self.debugLog("UDP dead-peer timeout (no pong for >10s)")
                self.onHostAliveChanged?(false)
                self.teardownOnQueue()
                self.onDisconnected?("Lost connection to host")
                return
            } else if now >= self.lastPongUptime && (now - self.lastPongUptime) > 4_500_000 {
                self.onHostAliveChanged?(false)
            }
            self.sendClockPingOnQueue()
        }
        timer.resume()
        pingTimer = timer
    }

    private func teardownOnQueue() {
        active = false
        pingTimer?.cancel()
        pingTimer = nil
        udpConn?.stateUpdateHandler = nil
        udpConn?.pathUpdateHandler = nil
        udpConn?.cancel()
        udpConn = nil
        kC2H = nil
        kH2C = nil
    }

    private func connectTcpHost(host: String, port: Int) async throws -> NWConnection {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedHost.isEmpty, (1...65535).contains(port), let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            throw SessionError.invalidAddress
        }
        let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(trimmedHost), port: nwPort)
        return try await connectTcpEndpoint(
            endpoint,
            displayLabel: "\(trimmedHost):\(port)",
            preferIPv4: false,
            timeoutSeconds: Self.handshakeTimeoutSeconds
        )
    }

    private func connectTcpEndpoint(
        _ endpoint: NWEndpoint,
        displayLabel: String,
        preferIPv4: Bool,
        timeoutSeconds: Double
    ) async throws -> NWConnection {
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        tcpOptions.connectionTimeout = max(2, Int(ceil(timeoutSeconds)))
        let params = NWParameters(tls: nil, tcp: tcpOptions)
        params.allowLocalEndpointReuse = true
        params.includePeerToPeer = true
        if preferIPv4,
           let ipOptions = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ipOptions.version = .v4
        }
        let conn = NWConnection(to: endpoint, using: params)

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let state = ConnectGuard()

            let finish: @Sendable (Result<Void, Error>) -> Void = { result in
                guard state.claim() else { return }
                conn.pathUpdateHandler = nil
                if case .failure = result {
                    conn.cancel()
                }
                cont.resume(with: result)
            }

            conn.pathUpdateHandler = { path in
                Self.debugLog("TCP[\(displayLabel)] path=\(path.status) interfaces=\(path.availableInterfaces.map(\.name))")
                if Self.isLocalNetworkDenied(path: path) {
                    finish(.failure(SessionError.disconnected("Local Network permission denied — enable GamePad in iOS Settings")))
                }
            }

            conn.stateUpdateHandler = { nwState in
                Self.debugLog("TCP[\(displayLabel), v4=\(preferIPv4)] state=\(nwState)")
                switch nwState {
                case .ready:
                    finish(.success(()))
                case .waiting(let err):
                    if Self.isLocalNetworkPermissionError(err, path: conn.currentPath) {
                        finish(.failure(SessionError.disconnected("Local Network permission denied — enable GamePad in iOS Settings")))
                    } else if case .posix(.ECONNREFUSED) = err {
                        finish(.failure(SessionError.disconnected("Connection refused by \(displayLabel) — make sure GamePad Host is running")))
                    } else {
                        state.setWaitingReason(Self.describeNetworkError(err, path: conn.currentPath))
                    }
                case .failed(let err):
                    finish(.failure(SessionError.disconnected(Self.describeNetworkError(err, path: conn.currentPath))))
                case .cancelled:
                    finish(.failure(SessionError.disconnected("Connection cancelled")))
                default:
                    break
                }
            }

            let work = DispatchWorkItem {
                if let reason = state.waitingReason() {
                    finish(.failure(SessionError.disconnected("Timed out connecting to \(displayLabel) (\(reason))")))
                } else {
                    finish(.failure(SessionError.disconnected("Timed out connecting to \(displayLabel) — check Wi-Fi, firewall, and GamePad Host")))
                }
            }
            state.setTimeout(work)
            queue.asyncAfter(deadline: .now() + timeoutSeconds, execute: work)
            conn.start(queue: queue)
        }
        return conn
    }

    private func sendTcpFrame(_ conn: NWConnection, channel: Channel, msgType: UInt8, payload: Data) async throws {
        let header = PacketHeader(
            channel: channel,
            msgType: msgType,
            flags: 0,
            sequence: 0,
            timestampUs: Self.nowUs(),
            payloadLen: UInt16(payload.count)
        )
        var raw = Data(capacity: ProtocolConstants.headerSize + payload.count)
        raw.append(header.encode())
        raw.append(payload)
        let framed = try TcpFraming.encodeFrame(raw)

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let guardBox = ConnectGuard()
            let timeout = DispatchWorkItem {
                guard guardBox.claim() else { return }
                conn.cancel()
                cont.resume(throwing: SessionError.disconnected("Handshake send timed out"))
            }
            guardBox.setTimeout(timeout)
            queue.asyncAfter(deadline: .now() + Self.handshakeTimeoutSeconds, execute: timeout)

            conn.send(content: framed, completion: .contentProcessed { err in
                guard guardBox.claim() else { return }
                if let err {
                    cont.resume(throwing: SessionError.disconnected(Self.describeNetworkError(err, path: conn.currentPath)))
                } else {
                    cont.resume()
                }
            })
        }
    }

    private func receiveTcpFrame(_ conn: NWConnection) async throws -> (PacketHeader, Data) {
        let lenData = try await receiveExact(conn, count: 4)
        let len: UInt32 = lenData.readBigEndian(at: 0)
        let frameLen = Int(len)
        guard frameLen >= ProtocolConstants.headerSize && frameLen <= ProtocolConstants.maxFrameSize else {
            throw ProtocolError.frameOutOfBounds(frameLen)
        }
        let body = try await receiveExact(conn, count: frameLen)
        let header = try PacketHeader.decode(from: body)
        let payload = Data(body.dropFirst(ProtocolConstants.headerSize))
        return (header, payload)
    }

    private func receiveExact(_ conn: NWConnection, count: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            let guardBox = ConnectGuard()
            var buffer = Data()
            buffer.reserveCapacity(count)

            let timeout = DispatchWorkItem {
                guard guardBox.claim() else { return }
                conn.cancel()
                cont.resume(throwing: SessionError.disconnected("Host did not respond to handshake"))
            }
            guardBox.setTimeout(timeout)
            queue.asyncAfter(deadline: .now() + Self.handshakeTimeoutSeconds, execute: timeout)

            func finish(_ result: Result<Data, Error>) {
                guard guardBox.claim() else { return }
                cont.resume(with: result)
            }

            func readNext() {
                let remaining = count - buffer.count
                guard remaining > 0 else {
                    finish(.success(buffer))
                    return
                }
                conn.receive(minimumIncompleteLength: 1, maximumLength: remaining) { data, _, isComplete, error in
                    if let data, !data.isEmpty {
                        buffer.append(data)
                        if buffer.count == count {
                            finish(.success(buffer))
                            return
                        }
                    }
                    if let error {
                        finish(.failure(SessionError.disconnected(Self.describeNetworkError(error, path: conn.currentPath))))
                        return
                    }
                    if isComplete {
                        finish(.failure(SessionError.disconnected("Host closed connection")))
                        return
                    }
                    readNext()
                }
            }

            readNext()
        }
    }

    private final class ConnectGuard: @unchecked Sendable {
        private let lock = NSLock()
        private var resumed = false
        private var timeout: DispatchWorkItem?
        private var lastReason: String?

        func setTimeout(_ item: DispatchWorkItem) {
            lock.lock()
            if resumed {
                lock.unlock()
                item.cancel()
                return
            }
            timeout = item
            lock.unlock()
        }

        func setWaitingReason(_ reason: String) {
            lock.lock()
            lastReason = reason
            lock.unlock()
        }

        func waitingReason() -> String? {
            lock.lock()
            defer { lock.unlock() }
            return lastReason
        }

        func claim() -> Bool {
            lock.lock()
            guard !resumed else { lock.unlock(); return false }
            resumed = true
            let work = timeout
            timeout = nil
            lock.unlock()
            work?.cancel()
            return true
        }
    }

    private static func debugLog(_ message: @autoclosure () -> String) {
        #if DEBUG
        print("[GamePadNet] \(message())")
        #endif
    }

    private static func isLocalNetworkDenied(path: NWPath?) -> Bool {
        guard let path else { return false }
        if #available(iOS 14.2, macOS 11.0, *) {
            return path.unsatisfiedReason == .localNetworkDenied
        }
        return false
    }

    private static func isLocalNetworkPermissionError(_ err: NWError, path: NWPath?) -> Bool {
        if isLocalNetworkDenied(path: path) {
            return true
        }
        switch err {
        case .dns(let code):
            if code == -65570 || code == -65555 { return true }
        case .posix(let code):
            if code == .EPERM || code == .EACCES { return true }
        default:
            break
        }
        let desc = "\(err) \(err.localizedDescription)"
        return desc.contains("65555")
            || desc.contains("65570")
            || desc.localizedCaseInsensitiveContains("policy")
            || desc.localizedCaseInsensitiveContains("not permitted")
    }

    private static func describeNetworkError(_ err: NWError, path: NWPath?) -> String {
        if isLocalNetworkPermissionError(err, path: path) {
            return "Local Network permission denied"
        }
        switch err {
        case .posix(let code):
            switch code {
            case .ECONNREFUSED: return "Connection refused"
            case .EHOSTUNREACH: return "Host unreachable — verify same Wi-Fi network"
            case .ENETUNREACH: return "Network unreachable — check Wi-Fi"
            case .EHOSTDOWN: return "Host is offline or asleep"
            case .ETIMEDOUT: return "Host did not respond"
            case .ECONNRESET: return "Connection reset by host"
            default: return String(cString: strerror(code.rawValue))
            }
        case .dns(let code):
            return "DNS/Bonjour error (\(code))"
        default:
            return err.localizedDescription
        }
    }

    private static func pairStatusMessage(_ status: UInt8?) -> String {
        switch status {
        case 0x03: return "Pairing is closed on host — open Pair dialog on your computer"
        case 0x04: return "Too many pairing attempts — wait a moment and try again"
        case 0x05: return "Host is full — P2–P4 multiplayer requires GamePad Pro"
        default: return "Incorrect PIN or pairing window closed"
        }
    }

    private static func reconnectStatusMessage(_ status: UInt8?) -> String {
        switch status {
        case 0x02: return "Host revoked this device. Re-pair required."
        case 0x04: return "Too many reconnect attempts — wait a moment and try again"
        case 0x05: return "Host is full — P2–P4 multiplayer requires GamePad Pro"
        default: return "Reconnect rejected by host"
        }
    }

    private static func nowUs() -> UInt64 {
        UInt64(DispatchTime.now().uptimeNanoseconds / 1000)
    }
}
