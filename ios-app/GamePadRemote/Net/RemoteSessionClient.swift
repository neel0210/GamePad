import CryptoKit
import Foundation
import Network
import UIKit

public enum SessionError: Error, LocalizedError {
    case message(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .message(let text): return text
        case .cancelled: return "Pairing cancelled"
        }
    }
}

/// Protocol v2 session client, mirroring the Android `RemoteSessionClient`:
/// SPAKE2-P256 pairing over TCP, SESSION_HELLO mutual re-authentication on
/// reconnect, then ChaCha20-Poly1305 encrypted UDP with one monotonic
/// sequence counter per direction. Input is fail-closed: nothing is sent
/// before a successful handshake establishes session keys.
public final class RemoteSessionClient {
    private static let handshakeDeadlineSeconds: TimeInterval = 10
    private static let udpReceiveBufferBytes = 4096

    public var onHostDisconnected: ((String) -> Void)?
    public var onHostVersionReceived: ((String) -> Void)?
    public var onLatencyMs: ((Double) -> Void)?
    public var localAppVersion: String = "0.03"

    private let queue = DispatchQueue(label: "gamepad.session", qos: .userInteractive)
    private let stateLock = NSLock()

    private var udpConnection: NWConnection?
    private var c2hKey: Data?
    private var h2cKey: Data?
    private var txSequence: UInt64 = 0
    private let rxReplay = ReplayGuard()
    private var generation: UInt64 = 0
    private var clockTask: Task<Void, Never>?
    private var lastAuthenticatedRxAt = Date.distantPast
    private var sessionStartedAt = Date.distantPast

    private var handshakeGeneration: UInt64 = 0
    private var handshakeConnection: NWConnection?

    public init() {}

    // MARK: - Handshake cancellation

    public func cancelHandshake() {
        stateLock.lock()
        handshakeGeneration &+= 1
        let connection = handshakeConnection
        handshakeConnection = nil
        stateLock.unlock()
        connection?.cancel()
    }

    private func beginHandshake() -> UInt64 {
        stateLock.lock()
        handshakeGeneration &+= 1
        let gen = handshakeGeneration
        let previous = handshakeConnection
        handshakeConnection = nil
        stateLock.unlock()
        previous?.cancel()
        return gen
    }

    private func requireHandshakeCurrent(_ gen: UInt64) throws {
        stateLock.lock()
        let current = handshakeGeneration
        stateLock.unlock()
        if current != gen { throw SessionError.cancelled }
    }

    private func registerHandshakeConnection(_ connection: NWConnection, gen: UInt64) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard handshakeGeneration == gen else { return false }
        handshakeConnection = connection
        return true
    }

    private func clearHandshakeConnection(_ connection: NWConnection) {
        stateLock.lock()
        if handshakeConnection === connection {
            handshakeConnection = nil
        }
        stateLock.unlock()
    }

    // MARK: - Pairing

    public func pairWithPin(
        address: String,
        port: Int,
        pin: String,
        hostName: String
    ) async throws -> TrustedHost {
        guard pin.count == 6, pin.allSatisfy({ $0.isNumber }) else {
            throw SessionError.message("Enter the 6-digit PIN shown by GamePad Host")
        }
        return try await pairInternal(
            address: address,
            port: port,
            authMode: ProtocolConstants.authModePin,
            secret: Data(pin.utf8),
            hostName: hostName
        )
    }

    public func pairWithQrSecret(
        address: String,
        port: Int,
        secretHex: String,
        hostName: String
    ) async throws -> TrustedHost {
        guard let secret = Data(hexString: secretHex), secret.count == 16 else {
            throw SessionError.message("Invalid QR secret")
        }
        return try await pairInternal(
            address: address,
            port: port,
            authMode: ProtocolConstants.authModeQrSecret,
            secret: secret,
            hostName: hostName
        )
    }

    private func pairInternal(
        address: String,
        port: Int,
        authMode: UInt8,
        secret: Data,
        hostName: String
    ) async throws -> TrustedHost {
        let gen = beginHandshake()
        let w = CryptoEngine.deriveSpake2W(secret: secret, authMode: authMode)
        let start = try CryptoEngine.spake2ClientStart(w: w)
        let clientNonce = CryptoEngine.randomBytes(16)
        let deviceId = CryptoEngine.randomBytes(16)
        let nameBytes = await Self.deviceNameBytes()

        let connection = try makeTcpConnection(address: address, port: port)
        guard registerHandshakeConnection(connection, gen: gen) else {
            connection.cancel()
            throw SessionError.cancelled
        }
        defer {
            connection.cancel()
            clearHandshakeConnection(connection)
        }
        let deadline = Date().addingTimeInterval(Self.handshakeDeadlineSeconds)
        try await connect(connection, deadline: deadline)
        try requireHandshakeCurrent(gen)

        // 1. PAIR_REQUEST: authMode || clientNonce || pA || nameLen || name
        var request = Data()
        request.append(authMode)
        request.append(clientNonce)
        request.append(start.pA)
        request.appendBigEndian(UInt16(nameBytes.count))
        request.append(nameBytes)
        try await sendTcpFrame(connection, msgType: ControlMsg.pairRequest, sequence: 0, payload: request, deadline: deadline)

        // 2. PAIR_CHALLENGE: hostNonce || pB (or PAIR_RESULT on rejection)
        let challengeFrame = try await readTcpFrame(connection, deadline: deadline)
        let challengeHeader = try PacketHeader.decode(from: challengeFrame)
        let challengePayload = challengeFrame.dropFirst(ProtocolConstants.headerSize)
        if challengeHeader.channel == .control && challengeHeader.msgType == ControlMsg.pairResult {
            let status = challengePayload.first ?? 1
            switch status {
            case 3:
                throw SessionError.message("Pairing window closed — click New PIN on host")
            case 1, 4:
                throw SessionError.message("Too many attempts — wait 30s and retry")
            default:
                throw SessionError.message("PIN expired or rejected — click New PIN on host")
            }
        }
        guard challengeHeader.channel == .control,
              challengeHeader.msgType == ControlMsg.pairChallenge,
              challengePayload.count == 81 else {
            throw SessionError.message("Unexpected challenge frame from host")
        }
        let hostNonce = Data(challengePayload.prefix(16))
        let pB = Data(challengePayload.suffix(65))

        let spake = try CryptoEngine.spake2ClientCompute(
            w: w, x: start.x, pA: start.pA, pB: pB
        )

        try requireHandshakeCurrent(gen)
        // 3. PAIR_VERIFY: deviceId || cA
        var verify = Data()
        verify.append(deviceId)
        verify.append(spake.cA)
        try await sendTcpFrame(connection, msgType: ControlMsg.pairVerify, sequence: 1, payload: verify, deadline: deadline)

        // 4. PAIR_RESULT: status || [hostId || cB]
        let resultFrame = try await readTcpFrame(connection, deadline: deadline)
        let resultHeader = try PacketHeader.decode(from: resultFrame)
        guard resultHeader.channel == .control,
              resultHeader.msgType == ControlMsg.pairResult else {
            throw SessionError.message("Unexpected result frame from host")
        }
        let resultPayload = resultFrame.dropFirst(ProtocolConstants.headerSize)
        guard resultPayload.count == 49, resultPayload.first == 0 else {
            throw SessionError.message("Pairing rejected by host (wrong PIN/QR or locked out)")
        }
        let hostId = Data(resultPayload.dropFirst().prefix(16))
        let hostMac = Data(resultPayload.suffix(32))
        guard CryptoEngine.constantTimeEqual(hostMac, spake.expectedCB) else {
            throw SessionError.message("Host pairing confirmation MAC mismatch")
        }

        let rootPsk = CryptoEngine.deriveRootPskData(
            ke: spake.ke,
            clientNonce: clientNonce,
            hostNonce: hostNonce,
            deviceId: deviceId
        )
        let keys = CryptoEngine.directionalKeyData(
            rootPsk: rootPsk,
            clientNonce: clientNonce,
            hostNonce: hostNonce
        )
        let trusted = TrustedHost(
            id: hostId.hexString,
            name: hostName,
            address: address,
            port: port,
            deviceIdHex: deviceId.hexString,
            rootPskBase64: rootPsk.base64EncodedString()
        )

        try requireHandshakeCurrent(gen)
        guard startActiveUdpSession(
            address: address, port: port, c2hKey: keys.c2h, h2cKey: keys.h2c,
            expectedHandshakeGen: gen
        ) else {
            throw SessionError.cancelled
        }
        return trusted
    }

    // MARK: - Reconnect (mutual re-authentication)

    public func reconnectAndStartSession(
        host: DiscoveredHost,
        trusted: TrustedHost
    ) async throws {
        let gen = beginHandshake()
        guard let deviceId = Data(hexString: trusted.deviceIdHex), deviceId.count == 16 else {
            throw SessionError.message("Corrupt stored device identity; re-pair required")
        }
        guard let rootPsk = Data(base64Encoded: trusted.rootPskBase64), rootPsk.count == 32 else {
            throw SessionError.message("Corrupt stored root key; re-pair required")
        }
        let clientNonce = CryptoEngine.randomBytes(16)
        let nameBytes = await Self.deviceNameBytes()

        let connection = try makeTcpConnection(address: host.address, port: host.port)
        guard registerHandshakeConnection(connection, gen: gen) else {
            connection.cancel()
            throw SessionError.cancelled
        }
        defer {
            connection.cancel()
            clearHandshakeConnection(connection)
        }
        let deadline = Date().addingTimeInterval(Self.handshakeDeadlineSeconds)
        try await connect(connection, deadline: deadline)
        try requireHandshakeCurrent(gen)

        // 1. SESSION_HELLO: deviceId || clientNonce || nameLen || name
        var hello = Data()
        hello.append(deviceId)
        hello.append(clientNonce)
        hello.appendBigEndian(UInt16(nameBytes.count))
        hello.append(nameBytes)
        try await sendTcpFrame(connection, msgType: ControlMsg.sessionHello, sequence: 0, payload: hello, deadline: deadline)

        // 2. SESSION_CHALLENGE: hostNonce || host MAC
        let challengeFrame = try await readTcpFrame(connection, deadline: deadline)
        let challengeHeader = try PacketHeader.decode(from: challengeFrame)
        if challengeHeader.channel == .control
            && challengeHeader.msgType == ControlMsg.pairResult {
            let status = challengeFrame.dropFirst(ProtocolConstants.headerSize).first ?? 1
            switch status {
            case 2:
                throw SessionError.message("Host revoked trust for this device. Please re-pair.")
            case 4:
                throw SessionError.message("Too many reconnect attempts — wait a few seconds and retry.")
            default:
                throw SessionError.message("Host rejected the session. Please re-pair.")
            }
        }
        guard challengeHeader.channel == .control,
              challengeHeader.msgType == ControlMsg.sessionChallenge else {
            throw SessionError.message("Unexpected re-auth challenge from host")
        }
        let challengePayload = challengeFrame.dropFirst(ProtocolConstants.headerSize)
        guard challengePayload.count == 48 else {
            throw SessionError.message("Malformed SESSION_CHALLENGE from host")
        }
        let hostNonce = Data(challengePayload.prefix(16))
        let hostMac = Data(challengePayload.suffix(32))
        let expectedHostMac = CryptoEngine.hmacSha256(
            key: rootPsk,
            parts: [Data("gamepad-v2-reauth-host".utf8), deviceId, clientNonce, hostNonce]
        )
        guard CryptoEngine.constantTimeEqual(hostMac, expectedHostMac) else {
            throw SessionError.message("Host re-auth MAC mismatch")
        }

        try requireHandshakeCurrent(gen)
        // 3. SESSION_FINISH: client MAC
        let clientMac = CryptoEngine.hmacSha256(
            key: rootPsk,
            parts: [Data("gamepad-v2-reauth-client".utf8), deviceId, clientNonce, hostNonce]
        )
        try await sendTcpFrame(connection, msgType: ControlMsg.sessionFinish, sequence: 1, payload: clientMac, deadline: deadline)

        // 4. PAIR_RESULT ack
        let resultFrame = try await readTcpFrame(connection, deadline: deadline)
        let resultHeader = try PacketHeader.decode(from: resultFrame)
        guard resultHeader.channel == .control,
              resultHeader.msgType == ControlMsg.pairResult else {
            throw SessionError.message("Expected PAIR_RESULT ack from host")
        }
        let resultPayload = resultFrame.dropFirst(ProtocolConstants.headerSize)
        guard resultPayload.count == 49, resultPayload.first == 0 else {
            throw SessionError.message("Session re-auth rejected by host")
        }
        let hostIdHex = Data(resultPayload.dropFirst().prefix(16)).hexString
        guard hostIdHex == trusted.id else {
            throw SessionError.message("Host identity mismatch; re-pair required")
        }
        let ackMac = Data(resultPayload.suffix(32))
        let expectedAck = CryptoEngine.hmacSha256(
            key: rootPsk,
            parts: [Data("gamepad-v2-reauth-ack".utf8), clientNonce, hostNonce]
        )
        guard CryptoEngine.constantTimeEqual(ackMac, expectedAck) else {
            throw SessionError.message("Host re-auth ack mismatch")
        }

        let keys = CryptoEngine.directionalKeyData(
            rootPsk: rootPsk,
            clientNonce: clientNonce,
            hostNonce: hostNonce
        )
        try requireHandshakeCurrent(gen)
        guard startActiveUdpSession(
            address: host.address, port: host.port, c2hKey: keys.c2h, h2cKey: keys.h2c,
            expectedHandshakeGen: gen
        ) else {
            throw SessionError.cancelled
        }
    }

    // MARK: - TCP helpers

    private func makeTcpConnection(address: String, port: Int) throws -> NWConnection {
        guard (1...65535).contains(port),
              let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else {
            throw SessionError.message("Invalid host port")
        }
        var host = address.trimmingCharacters(in: .whitespaces)
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        if host.contains(":") {
            throw SessionError.message(
                "IPv6 host addresses are not supported by current GamePad hosts. Use the computer's IPv4 LAN address."
            )
        }
        let isIpLiteral = host.split(separator: ".").count == 4
            && host.allSatisfy { $0.isNumber || $0 == "." }
        if isIpLiteral {
            guard QrPairingParser.isPrivateOrLinkLocalHost(host) else {
                throw SessionError.message(
                    "GamePad only connects to private LAN addresses. Check the host IP."
                )
            }
        } else {
            guard host.lowercased().hasSuffix(".local"),
                  QrPairingParser.isValidIpOrHost(host) else {
                throw SessionError.message(
                    "Enter the computer's private LAN IP address (for example 192.168.1.20)."
                )
            }
        }
        return NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
    }

    private func connect(_ connection: NWConnection, deadline: Date) async throws {
        let timeout = max(0.1, deadline.timeIntervalSinceNow)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let box = ResumeOnceThrowingBox(continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    box.resume(returning: ())
                case .failed(let error):
                    box.resume(throwing: SessionError.message(
                        "Could not reach host over Wi-Fi. Check the host app and IP. (\(error.localizedDescription))"
                    ))
                case .cancelled:
                    box.resume(throwing: SessionError.cancelled)
                case .waiting:
                    // Transient (e.g. Local Network permission prompt or
                    // route not ready yet); the handshake deadline bounds it.
                    break
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                box.resume(throwing: SessionError.message("Handshake timed out"))
                connection.cancel()
            }
        }
    }

    private func sendTcpFrame(
        _ connection: NWConnection,
        msgType: UInt8,
        sequence: UInt64,
        payload: Data,
        deadline: Date
    ) async throws {
        let header = PacketHeader(
            channel: .control,
            msgType: msgType,
            flags: 0,
            sequence: sequence,
            timestampUs: monotonicMicroseconds(),
            payloadLen: payload.count
        )
        var frame = Data()
        frame.appendBigEndian(UInt32(ProtocolConstants.headerSize + payload.count))
        frame.append(header.encoded())
        frame.append(payload)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let box = ResumeOnceThrowingBox(continuation)
            connection.send(content: frame, completion: .contentProcessed { error in
                if let error {
                    box.resume(throwing: SessionError.message(
                        "Failed to send to host (\(error.localizedDescription))"
                    ))
                } else {
                    box.resume(returning: ())
                }
            })
            let timeout = max(0.1, deadline.timeIntervalSinceNow)
            queue.asyncAfter(deadline: .now() + timeout) {
                box.resume(throwing: SessionError.message("Handshake timed out"))
                connection.cancel()
            }
        }
    }

    private func readTcpFrame(_ connection: NWConnection, deadline: Date) async throws -> Data {
        let lengthData = try await receiveExact(connection, count: 4, deadline: deadline)
        let totalLength = Int(lengthData.readBigEndianUInt32(at: 0))
        guard totalLength >= ProtocolConstants.headerSize,
              totalLength <= ProtocolConstants.maxTcpFrameBytes else {
            throw SessionError.message("Invalid TCP frame size from host: \(totalLength)")
        }
        let frame = try await receiveExact(connection, count: totalLength, deadline: deadline)
        let header = try PacketHeader.decode(from: frame)
        guard header.channel == .control,
              header.flags == 0,
              header.payloadLen == totalLength - ProtocolConstants.headerSize else {
            throw SessionError.message("Malformed handshake frame from host")
        }
        return frame
    }

    private func receiveExact(
        _ connection: NWConnection,
        count: Int,
        deadline: Date
    ) async throws -> Data {
        let timeout = max(0.1, deadline.timeIntervalSinceNow)
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            let box = ResumeOnceThrowingBox(continuation)
            connection.receive(
                minimumIncompleteLength: count,
                maximumLength: count
            ) { data, _, isComplete, error in
                if let data, data.count == count {
                    box.resume(returning: data)
                } else if let error {
                    box.resume(throwing: SessionError.message(
                        "Connection to host failed (\(error.localizedDescription))"
                    ))
                } else if isComplete {
                    box.resume(throwing: SessionError.message("Host closed the connection"))
                } else {
                    box.resume(throwing: SessionError.message("Short read from host"))
                }
            }
            queue.asyncAfter(deadline: .now() + timeout) {
                box.resume(throwing: SessionError.message("Handshake timed out"))
                connection.cancel()
            }
        }
    }

    @MainActor
    private static func deviceNameBytes() -> Data {
        let raw = UIDevice.current.name.trimmingCharacters(in: .whitespaces)
        let name = raw.isEmpty ? "iPhone" : raw
        var bytes = Data(name.utf8)
        while bytes.count > ProtocolConstants.maxDeviceNameBytes {
            bytes.removeLast()
        }
        // Never split a UTF-8 sequence at the cap.
        while !bytes.isEmpty, String(data: bytes, encoding: .utf8) == nil {
            bytes.removeLast()
        }
        return bytes
    }

    // MARK: - UDP session

    private func startActiveUdpSession(
        address: String,
        port: Int,
        c2hKey: Data,
        h2cKey: Data,
        expectedHandshakeGen: UInt64
    ) -> Bool {
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else {
            return false
        }
        let connection = NWConnection(
            host: NWEndpoint.Host(address),
            port: nwPort,
            using: .udp
        )

        stateLock.lock()
        guard handshakeGeneration == expectedHandshakeGen else {
            stateLock.unlock()
            connection.cancel()
            return false
        }
        let oldConnection = udpConnection
        let oldClockTask = clockTask
        clockTask = nil
        generation &+= 1
        let gen = generation
        udpConnection = connection
        self.c2hKey = c2hKey
        self.h2cKey = h2cKey
        txSequence = 0
        sessionStartedAt = Date()
        lastAuthenticatedRxAt = Date()
        stateLock.unlock()
        oldClockTask?.cancel()
        oldConnection?.cancel()
        rxReplay.reset()

        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            if case .failed = state {
                self.handleSessionFailure(gen: gen, reason: "Connection to host lost")
            }
        }
        connection.start(queue: queue)
        receiveLoop(connection: connection, gen: gen)

        let task = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            self.sendVersionInfo(gen: gen)
            while !Task.isCancelled {
                self.sendClockSyncPing(gen: gen)
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if Task.isCancelled { return }
                self.stateLock.lock()
                let stale = self.generation == gen
                    && Date().timeIntervalSince(self.lastAuthenticatedRxAt) > 8
                    && Date().timeIntervalSince(self.sessionStartedAt) > 8
                self.stateLock.unlock()
                if stale {
                    self.handleSessionFailure(gen: gen, reason: "Connection to host lost")
                    return
                }
            }
        }
        stateLock.lock()
        if generation == gen {
            clockTask = task
            stateLock.unlock()
        } else {
            stateLock.unlock()
            task.cancel()
        }
        return true
    }

    public func stopSession(sendNotice: Bool) {
        stateLock.lock()
        let task = clockTask
        clockTask = nil
        generation &+= 1
        let connection = udpConnection
        var notice: Data?
        if sendNotice, let key = c2hKey, connection != nil {
            txSequence &+= 1
            let sequence = txSequence
            let header = PacketHeader(
                channel: .control,
                msgType: ControlMsg.disconnect,
                flags: ProtocolConstants.flagEncrypted,
                sequence: sequence,
                timestampUs: monotonicMicroseconds(),
                payloadLen: 0
            )
            let headerBytes = header.encoded()
            if let nonce = try? CryptoEngine.buildNonce(
                direction: .phoneToMac, sequence: sequence
            ), let sealed = try? CryptoEngine.encrypt(
                key: SymmetricKey(data: key), nonce: nonce,
                plaintext: Data(), aad: headerBytes
            ) {
                notice = headerBytes + sealed
            }
        }
        udpConnection = nil
        c2hKey = nil
        h2cKey = nil
        txSequence = 0
        stateLock.unlock()
        task?.cancel()
        rxReplay.reset()
        if let connection, let notice {
            // Flush before cancelling so the host actually sees the
            // disconnect instead of waiting for its watchdog.
            connection.send(content: notice, completion: .contentProcessed { _ in
                connection.cancel()
            })
            queue.asyncAfter(deadline: .now() + 0.25) {
                connection.cancel()
            }
        } else {
            connection?.cancel()
        }
    }

    public var isSessionActive: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return c2hKey != nil && udpConnection != nil
    }

    private func handleSessionFailure(gen: UInt64, reason: String) {
        stateLock.lock()
        let isCurrent = generation == gen && c2hKey != nil
        stateLock.unlock()
        guard isCurrent else { return }
        stopSession(sendNotice: false)
        onHostDisconnected?(reason)
    }

    private func receiveLoop(connection: NWConnection, gen: UInt64) {
        connection.receiveMessage { [weak self] data, _, isComplete, error in
            guard let self else { return }
            self.stateLock.lock()
            let isCurrent = self.generation == gen
            self.stateLock.unlock()
            guard isCurrent else { return }
            if let data, !data.isEmpty {
                self.handleIncomingUdp(gen: gen, data: data)
            }
            if error != nil || isComplete {
                self.handleSessionFailure(gen: gen, reason: "Connection to host lost")
                return
            }
            self.receiveLoop(connection: connection, gen: gen)
        }
    }

    private func handleIncomingUdp(gen: UInt64, data: Data) {
        guard data.count >= ProtocolConstants.headerSize + ProtocolConstants.aeadTagSize else {
            return
        }
        stateLock.lock()
        let key = h2cKey
        let isCurrent = generation == gen
        stateLock.unlock()
        guard isCurrent, let key else { return } // Fail closed.

        guard let header = try? PacketHeader.decode(from: data) else { return }
        guard header.flags & ProtocolConstants.flagEncrypted != 0 else { return }

        let aad = data.prefix(ProtocolConstants.headerSize)
        let body = data.dropFirst(ProtocolConstants.headerSize)
        guard let nonce = try? CryptoEngine.buildNonce(
            direction: .macToPhone, sequence: header.sequence
        ),
            let payload = try? CryptoEngine.decrypt(
                key: SymmetricKey(data: key), nonce: nonce,
                ciphertextWithTag: Data(body), aad: Data(aad)
            ),
            payload.count == header.payloadLen else {
            return
        }
        stateLock.lock()
        let stillCurrent = generation == gen
        if stillCurrent {
            lastAuthenticatedRxAt = Date()
        }
        stateLock.unlock()
        guard stillCurrent, rxReplay.accept(header.sequence) else {
            return
        }

        switch header.channel {
        case .control:
            switch header.msgType {
            case ControlMsg.disconnect:
                stopSession(sendNotice: false)
                onHostDisconnected?("Host ended the session")
            case ControlMsg.clockSyncPong:
                if payload.count >= ClockSyncPong.size,
                   let pong = try? ClockSyncPong.decode(from: payload) {
                    let rttUs = max(0, pong.rttUs(t4: monotonicMicroseconds()))
                    onLatencyMs?(Double(rttUs) / 1000)
                }
            case ControlMsg.versionInfo:
                if !payload.isEmpty, payload.count <= 32,
                   let version = String(data: payload, encoding: .utf8)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !version.isEmpty {
                    onHostVersionReceived?(version)
                }
            default:
                break
            }
        case .input:
            break
        }
    }

    // MARK: - Sending

    @discardableResult
    private func enqueueProtected(
        channel: Channel,
        msgType: UInt8,
        payload: Data,
        timestampUs: UInt64? = nil,
        expectedGeneration: UInt64? = nil
    ) -> Bool {
        // Serialize sequence allocation + encrypt + send under the state
        // lock so packets cannot be reordered or leak into a newer session.
        stateLock.lock()
        defer { stateLock.unlock() }
        if let expectedGeneration, generation != expectedGeneration {
            return false
        }
        // Fail closed: never send plaintext over UDP, never send pre-auth.
        guard let key = c2hKey, let connection = udpConnection else { return false }

        txSequence &+= 1
        let sequence = txSequence
        let header = PacketHeader(
            channel: channel,
            msgType: msgType,
            flags: ProtocolConstants.flagEncrypted,
            sequence: sequence,
            timestampUs: timestampUs ?? monotonicMicroseconds(),
            payloadLen: payload.count
        )
        let headerBytes = header.encoded()
        guard let nonce = try? CryptoEngine.buildNonce(
            direction: .phoneToMac, sequence: sequence
        ),
            let sealed = try? CryptoEngine.encrypt(
                key: SymmetricKey(data: key), nonce: nonce,
                plaintext: payload, aad: headerBytes
            ) else {
            return false
        }
        var wire = headerBytes
        wire.append(sealed)
        connection.send(content: wire, completion: .contentProcessed { _ in })
        return true
    }

    public func sendGamepad(_ state: GamepadState) {
        enqueueProtected(channel: .input, msgType: InputMsg.gamepadState, payload: state.encoded())
    }

    public func sendTouch(_ touch: TouchEventPayload) {
        enqueueProtected(channel: .input, msgType: InputMsg.touchEvent, payload: touch.encoded())
    }

    public func sendMouse(_ mouse: MouseEventPayload) {
        enqueueProtected(channel: .input, msgType: InputMsg.mouseEvent, payload: mouse.encoded())
    }

    /// Returns false when the text exceeds the effective host limit.
    @discardableResult
    public func sendClipboard(_ text: String) -> Bool {
        let utf8 = Data(text.utf8)
        guard !utf8.isEmpty, utf8.count <= ProtocolConstants.maxClipboardBytes else {
            return false
        }
        return enqueueProtected(channel: .control, msgType: ControlMsg.clipboardSync, payload: utf8)
    }


    private func sendVersionInfo(gen: UInt64) {
        var bytes = Data(localAppVersion.trimmingCharacters(in: .whitespaces).utf8)
        while bytes.count > 32 { bytes.removeLast() }
        while !bytes.isEmpty, String(data: bytes, encoding: .utf8) == nil {
            bytes.removeLast()
        }
        guard !bytes.isEmpty else { return }
        enqueueProtected(
            channel: .control,
            msgType: ControlMsg.versionInfo,
            payload: bytes,
            expectedGeneration: gen
        )
    }

    private func sendClockSyncPing(gen: UInt64) {
        let t1 = monotonicMicroseconds()
        var payload = Data()
        payload.appendBigEndian(t1)
        enqueueProtected(
            channel: .control,
            msgType: ControlMsg.clockSyncPing,
            payload: payload,
            timestampUs: t1,
            expectedGeneration: gen
        )
    }
}

/// Resumes a throwing checked continuation exactly once from any queue.
final class ResumeOnceThrowingBox<T> {
    private var continuation: CheckedContinuation<T, Error>?
    private let lock = NSLock()

    init(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation = continuation
    }

    func resume(returning value: T) {
        take()?.resume(returning: value)
    }

    func resume(throwing error: Error) {
        take()?.resume(throwing: error)
    }

    private func take() -> CheckedContinuation<T, Error>? {
        lock.lock()
        defer { lock.unlock() }
        let pending = continuation
        continuation = nil
        return pending
    }
}
