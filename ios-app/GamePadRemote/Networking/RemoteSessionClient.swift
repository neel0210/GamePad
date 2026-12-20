import CryptoKit
import Darwin
import Foundation
import UIKit

public enum SessionError: LocalizedError {
    case cancelled
    case invalidAddress
    case invalidSecret
    case connectionFailed(String)
    case timeout
    case protocolError(String)
    case pairingRejected(String)

    public var errorDescription: String? {
        switch self {
        case .cancelled: return "Pairing cancelled"
        case .invalidAddress: return "Invalid host address"
        case .invalidSecret: return "Invalid QR secret"
        case .connectionFailed(let msg): return msg
        case .timeout: return "Handshake timed out"
        case .protocolError(let msg): return msg
        case .pairingRejected(let msg): return msg
        }
    }
}

public final class RemoteSessionClient {
    private static let handshakeTimeoutSec: TimeInterval = 5.0
    private static let handshakeDeadlineSec: TimeInterval = 10.0
    private static let maxClipboardBytes = 4096
    private static let maxDeviceNameBytes = 48

    private let stateLock = NSLock()
    private let txQueue = DispatchQueue(label: "com.gamepad.ios.tx", qos: .userInteractive)
    private let rxQueue = DispatchQueue(label: "com.gamepad.ios.rx", qos: .userInteractive)
    private let clockQueue = DispatchQueue(label: "com.gamepad.ios.clock", qos: .utility)

    private var udpFd: Int32 = -1
    private var peerStorage = sockaddr_storage()
    private var peerStorageLen: socklen_t = 0
    private var peerIpString: String = ""
    private var peerPort: UInt16 = 47890
    private var c2hKey: SymmetricKey?
    private var h2cKey: SymmetricKey?
    private var txSeq: UInt64 = 0
    private var rxReplay = ReplayWindow()
    private var sessionGen: UInt64 = 0
    private var clockTimer: DispatchSourceTimer?

    private var handshakeGen: UInt64 = 0
    private var activeHandshakeFd: Int32 = -1

    private let startTimeNs = DispatchTime.now().uptimeNanoseconds

    public var localAppVersion: String = "0.03"
    public var onRttSample: ((Double) -> Void)?
    public var onHostDisconnected: ((String) -> Void)?
    public var onHostVersionReceived: ((String) -> Void)?

    public init() {}

    deinit {
        cancelHandshake()
        stopSession(sendNotice: false)
    }

    public func cancelHandshake() {
        stateLock.lock()
        handshakeGen &+= 1
        let fd = activeHandshakeFd
        activeHandshakeFd = -1
        stateLock.unlock()
        if fd >= 0 {
            Darwin.shutdown(fd, SHUT_RDWR)
            close(fd)
        }
    }

    private func beginHandshake() -> UInt64 {
        stateLock.lock()
        handshakeGen &+= 1
        let gen = handshakeGen
        let oldFd = activeHandshakeFd
        activeHandshakeFd = -1
        stateLock.unlock()
        if oldFd >= 0 {
            Darwin.shutdown(oldFd, SHUT_RDWR)
            close(oldFd)
        }
        return gen
    }

    private func ensureHandshakeCurrent(_ gen: UInt64) throws {
        stateLock.lock()
        let ok = handshakeGen == gen
        stateLock.unlock()
        if !ok { throw SessionError.cancelled }
    }

    public func pairWithPin(address: String, port: UInt16, pin: String, hostName: String) async throws -> TrustedHost {
        try await pairInternal(
            address: address,
            port: port,
            authMode: ProtocolConstants.authModePin,
            secret: Data(pin.utf8),
            hostName: hostName
        )
    }

    public func pairWithQrSecret(address: String, port: UInt16, secretHex: String, hostName: String) async throws -> TrustedHost {
        guard let secret = Data(hexString: secretHex), secret.count == 16 else {
            throw SessionError.invalidSecret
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
        port: UInt16,
        authMode: UInt8,
        secret: Data,
        hostName: String
    ) async throws -> TrustedHost {
        let gen = beginHandshake()
        let deviceName = await MainActor.run { Self.currentDeviceNameBytes() }

        return try await Task.detached(priority: .userInitiated) { [self] in
            let w = CryptoEngine.deriveSpake2W(secret: secret, authMode: authMode)
            let start = try CryptoEngine.spake2ClientStart(w: w)
            let clientNonce = CryptoEngine.randomBytes(16)
            let deviceId = CryptoEngine.randomBytes(16)

            let deadline = Date().addingTimeInterval(Self.handshakeDeadlineSec)
            let (fd, peerAddr, peerLen, resolvedIp) = try Self.connectTcp(host: address, port: port, deadline: deadline)
            self.registerHandshakeFd(fd, gen: gen)
            defer { self.unregisterAndCloseHandshakeFd(fd) }

            try self.ensureHandshakeCurrent(gen)

            // 1. PAIR_REQUEST: authMode(1) || clientNonce(16) || pA(65) || nameLen(2) || name
            var reqPayload = Data(capacity: 1 + 16 + 65 + 2 + deviceName.count)
            reqPayload.append(authMode)
            reqPayload.append(clientNonce)
            reqPayload.append(start.pA)
            reqPayload.appendBigEndian(UInt16(deviceName.count))
            reqPayload.append(deviceName)
            try self.sendTcpFrame(fd: fd, msgType: ControlMsg.pairRequest, seq: 0, payload: reqPayload, deadline: deadline)

            // 2. PAIR_CHALLENGE
            let chFrame = try self.readTcpFrame(fd: fd, deadline: deadline)
            let chHdr = try PacketHeader.decode(from: chFrame)
            if chHdr.channel == .control && chHdr.msgType == ControlMsg.pairResult {
                let status = chFrame.count > ProtocolConstants.headerSize ? chFrame[ProtocolConstants.headerSize] : 1
                let msg: String
                switch status {
                case 3: msg = "Pairing window closed — click New PIN on host"
                case 4: msg = "Too many attempts — wait 30s and retry"
                default: msg = "PIN expired or rejected — click New PIN on host"
                }
                throw SessionError.pairingRejected(msg)
            }
            guard chHdr.channel == .control,
                  chHdr.msgType == ControlMsg.pairChallenge,
                  chFrame.count == ProtocolConstants.headerSize + 81 else {
                throw SessionError.protocolError("Unexpected pairing challenge")
            }
            let base = ProtocolConstants.headerSize
            let hostNonce = chFrame.subdata(in: base..<(base + 16))
            let pB = chFrame.subdata(in: (base + 16)..<(base + 81))

            let spake = try CryptoEngine.spake2ClientCompute(w: w, x: start.x, pA: start.pA, pB: pB)

            // 3. PAIR_VERIFY: deviceId(16) || cA(32)
            var verPayload = Data(capacity: 48)
            verPayload.append(deviceId)
            verPayload.append(spake.clientMac)
            try self.sendTcpFrame(fd: fd, msgType: ControlMsg.pairVerify, seq: 1, payload: verPayload, deadline: deadline)

            // 4. PAIR_RESULT: status(1) || [hostId(16) || cB(32)]
            let resFrame = try self.readTcpFrame(fd: fd, deadline: deadline)
            let resHdr = try PacketHeader.decode(from: resFrame)
            guard resHdr.channel == .control, resHdr.msgType == ControlMsg.pairResult else {
                throw SessionError.protocolError("Unexpected pairing result")
            }
            let resPayload = resFrame.subdata(in: ProtocolConstants.headerSize..<resFrame.count)
            guard let status = resPayload.first, status == 0 else {
                throw SessionError.pairingRejected("Pairing rejected by host (wrong PIN/QR or locked out)")
            }
            guard resPayload.count == 49 else {
                throw SessionError.protocolError("Malformed PAIR_RESULT")
            }
            let hostId = resPayload.subdata(in: 1..<17)
            let hostMac = resPayload.subdata(in: 17..<49)
            guard CryptoEngine.constantTimeEqual(hostMac, spake.expectedHostMac) else {
                throw SessionError.pairingRejected("Host pairing confirmation MAC mismatch")
            }

            let rootPsk = CryptoEngine.deriveRootPsk(
                ke: spake.ke,
                clientNonce: clientNonce,
                hostNonce: hostNonce,
                deviceId: deviceId
            )
            let (kC2H, kH2C) = CryptoEngine.deriveDirectionalKeys(
                rootPsk: rootPsk,
                clientNonce: clientNonce,
                hostNonce: hostNonce
            )
            let rootData = rootPsk.withUnsafeBytes { Data($0) }

            try self.ensureHandshakeCurrent(gen)
            let started = self.startUdpSession(
                peerStorage: peerAddr,
                peerStorageLen: peerLen,
                peerIp: resolvedIp,
                port: port,
                kC2H: kC2H,
                kH2C: kH2C,
                expectedHandshakeGen: gen
            )
            guard started else { throw SessionError.cancelled }

            return TrustedHost(
                id: hostId.hexString,
                name: hostName,
                address: resolvedIp,
                port: port,
                deviceIdHex: deviceId.hexString,
                rootPskBase64: rootData.base64EncodedString()
            )
        }.value
    }

    public func reconnect(to host: DiscoveredHost, trusted: TrustedHost) async throws {
        guard let deviceId = Data(hexString: trusted.deviceIdHex), deviceId.count == 16,
              let rootPskData = Data(base64Encoded: trusted.rootPskBase64), rootPskData.count == 32 else {
            throw SessionError.protocolError("Corrupt stored credentials. Please re-pair.")
        }
        let gen = beginHandshake()
        let deviceName = await MainActor.run { Self.currentDeviceNameBytes() }

        try await Task.detached(priority: .userInitiated) { [self] in
            let rootPsk = SymmetricKey(data: rootPskData)
            let clientNonce = CryptoEngine.randomBytes(16)
            let deadline = Date().addingTimeInterval(Self.handshakeDeadlineSec)

            let (fd, peerAddr, peerLen, resolvedIp) = try Self.connectTcp(host: host.address, port: host.port, deadline: deadline)
            self.registerHandshakeFd(fd, gen: gen)
            defer { self.unregisterAndCloseHandshakeFd(fd) }

            try self.ensureHandshakeCurrent(gen)

            // 1. SESSION_HELLO
            var helloPayload = Data(capacity: 34 + deviceName.count)
            helloPayload.append(deviceId)
            helloPayload.append(clientNonce)
            helloPayload.appendBigEndian(UInt16(deviceName.count))
            helloPayload.append(deviceName)
            try self.sendTcpFrame(fd: fd, msgType: ControlMsg.sessionHello, seq: 0, payload: helloPayload, deadline: deadline)

            // 2. SESSION_CHALLENGE
            let chFrame = try self.readTcpFrame(fd: fd, deadline: deadline)
            let chHdr = try PacketHeader.decode(from: chFrame)
            if chHdr.msgType == ControlMsg.pairResult {
                throw SessionError.pairingRejected("Host revoked trust for this device. Please re-pair.")
            }
            guard chHdr.channel == .control,
                  chHdr.msgType == ControlMsg.sessionChallenge,
                  chFrame.count == ProtocolConstants.headerSize + 48 else {
                throw SessionError.protocolError("Unexpected re-auth challenge")
            }
            let base = ProtocolConstants.headerSize
            let hostNonce = chFrame.subdata(in: base..<(base + 16))
            let hostMac = chFrame.subdata(in: (base + 16)..<(base + 48))
            let expectedHostMac = CryptoEngine.hmacSha256(
                key: rootPsk,
                label: "gamepad-v2-reauth-host",
                parts: [deviceId, clientNonce, hostNonce]
            )
            guard CryptoEngine.constantTimeEqual(hostMac, expectedHostMac) else {
                throw SessionError.pairingRejected("Host re-auth MAC mismatch")
            }

            // 3. SESSION_FINISH
            let clientFinish = CryptoEngine.hmacSha256(
                key: rootPsk,
                label: "gamepad-v2-reauth-client",
                parts: [deviceId, clientNonce, hostNonce]
            )
            try self.sendTcpFrame(fd: fd, msgType: ControlMsg.sessionFinish, seq: 1, payload: clientFinish, deadline: deadline)

            // 4. PAIR_RESULT ack
            let resFrame = try self.readTcpFrame(fd: fd, deadline: deadline)
            let resHdr = try PacketHeader.decode(from: resFrame)
            guard resHdr.channel == .control, resHdr.msgType == ControlMsg.pairResult else {
                throw SessionError.protocolError("Expected PAIR_RESULT ack")
            }
            let resPayload = resFrame.subdata(in: ProtocolConstants.headerSize..<resFrame.count)
            guard resPayload.count == 49, resPayload[0] == 0 else {
                throw SessionError.pairingRejected("Session re-auth rejected by host")
            }
            let hostIdHex = resPayload.subdata(in: 1..<17).hexString
            guard hostIdHex == trusted.id else {
                throw SessionError.pairingRejected("Host identity mismatch; please re-pair")
            }
            let ackMac = resPayload.subdata(in: 17..<49)
            let expectedAck = CryptoEngine.hmacSha256(
                key: rootPsk,
                label: "gamepad-v2-reauth-ack",
                parts: [clientNonce, hostNonce]
            )
            guard CryptoEngine.constantTimeEqual(ackMac, expectedAck) else {
                throw SessionError.pairingRejected("Host re-auth ack mismatch")
            }

            let (kC2H, kH2C) = CryptoEngine.deriveDirectionalKeys(
                rootPsk: rootPsk,
                clientNonce: clientNonce,
                hostNonce: hostNonce
            )
            try self.ensureHandshakeCurrent(gen)
            let started = self.startUdpSession(
                peerStorage: peerAddr,
                peerStorageLen: peerLen,
                peerIp: resolvedIp,
                port: host.port,
                kC2H: kC2H,
                kH2C: kH2C,
                expectedHandshakeGen: gen
            )
            guard started else { throw SessionError.cancelled }
        }.value
    }

    private func startUdpSession(
        peerStorage: sockaddr_storage,
        peerStorageLen: socklen_t,
        peerIp: String,
        port: UInt16,
        kC2H: SymmetricKey,
        kH2C: SymmetricKey,
        expectedHandshakeGen: UInt64
    ) -> Bool {
        stateLock.lock()
        guard handshakeGen == expectedHandshakeGen else {
            stateLock.unlock()
            return false
        }
        stateLock.unlock()

        stopSession(sendNotice: false)

        let family = Int32(peerStorage.ss_family)
        let fd = socket(family, SOCK_DGRAM, 0)
        guard fd >= 0 else { return false }

        if family == AF_INET {
            var tos: Int32 = 0x10 // IPTOS_LOWDELAY
            setsockopt(fd, IPPROTO_IP, IP_TOS, &tos, socklen_t(MemoryLayout<Int32>.size))
        }
        var tv = timeval(tv_sec: 1, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        stateLock.lock()
        sessionGen &+= 1
        let gen = sessionGen
        udpFd = fd
        self.peerStorage = peerStorage
        self.peerStorageLen = peerStorageLen
        self.peerIpString = peerIp
        self.peerPort = port
        self.c2hKey = kC2H
        self.h2cKey = kH2C
        self.txSeq = 0
        self.rxReplay.reset()
        stateLock.unlock()

        rxQueue.async { [weak self] in
            self?.receiveLoop(fd: fd, gen: gen)
        }

        let timer = DispatchSource.makeTimerSource(queue: clockQueue)
        timer.schedule(deadline: .now() + 0.05, repeating: 2.0)
        timer.setEventHandler { [weak self] in
            self?.sendClockSyncPing()
        }
        stateLock.lock()
        clockTimer = timer
        stateLock.unlock()
        timer.resume()

        sendVersionInfo()
        return true
    }

    public func stopSession(sendNotice: Bool = false) {
        if sendNotice {
            sendDisconnectNoticeSync()
        }
        stateLock.lock()
        sessionGen &+= 1
        let timer = clockTimer
        clockTimer = nil
        let fd = udpFd
        udpFd = -1
        c2hKey = nil
        h2cKey = nil
        txSeq = 0
        rxReplay.reset()
        peerIpString = ""
        stateLock.unlock()

        timer?.cancel()
        if fd >= 0 {
            close(fd)
        }
    }

    public func sendGamepad(_ state: GamepadState) {
        sendEncrypted(channel: .input, msgType: InputMsg.gamepadState, payload: state.encode())
    }

    public func sendNdsTouch(_ touch: TouchEventPayload) {
        sendEncrypted(channel: .input, msgType: InputMsg.touchEvent, payload: touch.encode())
    }

    public func sendMouse(_ mouse: MouseEventPayload) {
        sendEncrypted(channel: .input, msgType: InputMsg.mouseEvent, payload: mouse.encode())
    }

    public func sendClipboard(_ text: String) {
        let data = Data(text.utf8)
        guard !data.isEmpty, data.count <= Self.maxClipboardBytes else { return }
        sendEncrypted(channel: .control, msgType: ControlMsg.clipboardSync, payload: data)
    }

    private func sendVersionInfo() {
        let verBytes = Data(localAppVersion.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32).utf8)
        guard !verBytes.isEmpty else { return }
        sendEncrypted(channel: .control, msgType: ControlMsg.versionInfo, payload: verBytes)
    }

    private func sendClockSyncPing() {
        let t1 = nowUs()
        var payload = Data(capacity: 8)
        payload.appendBigEndian(t1)
        sendEncrypted(channel: .control, msgType: ControlMsg.clockSyncPing, payload: payload, timestampUs: t1)
    }

    private func sendDisconnectNoticeSync() {
        stateLock.lock()
        let fd = udpFd
        let key = c2hKey
        let addr = peerStorage
        let addrLen = peerStorageLen
        guard fd >= 0, let key else {
            stateLock.unlock()
            return
        }
        txSeq &+= 1
        let seq = txSeq
        stateLock.unlock()

        let wire = buildEncryptedFrame(key: key, channel: .control, msgType: ControlMsg.disconnect, seq: seq, ts: nowUs(), payload: Data())
        guard let wire else { return }
        Self.sendUdpRaw(fd: fd, wire: wire, addr: addr, addrLen: addrLen)
    }

    private func sendEncrypted(channel: Channel, msgType: UInt8, payload: Data, timestampUs: UInt64? = nil) {
        txQueue.async { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            let fd = self.udpFd
            let key = self.c2hKey
            let addr = self.peerStorage
            let addrLen = self.peerStorageLen
            guard fd >= 0, let key else {
                self.stateLock.unlock()
                return
            }
            self.txSeq &+= 1
            let seq = self.txSeq
            self.stateLock.unlock()

            let ts = timestampUs ?? self.nowUs()
            guard let wire = self.buildEncryptedFrame(key: key, channel: channel, msgType: msgType, seq: seq, ts: ts, payload: payload) else {
                return
            }
            Self.sendUdpRaw(fd: fd, wire: wire, addr: addr, addrLen: addrLen)
        }
    }

    private func buildEncryptedFrame(
        key: SymmetricKey,
        channel: Channel,
        msgType: UInt8,
        seq: UInt64,
        ts: UInt64,
        payload: Data
    ) -> Data? {
        let hdr = PacketHeader(
            channel: channel,
            msgType: msgType,
            flags: ProtocolConstants.flagEncrypted,
            sequence: seq,
            timestampUs: ts,
            payloadLen: UInt16(payload.count)
        ).encode()
        guard let nonce = try? CryptoEngine.buildNonce(direction: .phoneToHost, sequence: seq),
              let sealed = try? CryptoEngine.encrypt(key: key, nonce: nonce, plaintext: payload, aad: hdr) else {
            return nil
        }
        var wire = Data(capacity: hdr.count + sealed.count)
        wire.append(hdr)
        wire.append(sealed)
        return wire
    }

    private func receiveLoop(fd: Int32, gen: UInt64) {
        var buf = [UInt8](repeating: 0, count: 4096)
        while true {
            stateLock.lock()
            let active = sessionGen == gen && udpFd == fd
            let key = h2cKey
            let expectedIp = peerIpString
            let expectedPort = peerPort
            stateLock.unlock()
            if !active || key == nil { break }

            var srcAddr = sockaddr_storage()
            var srcLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let n = withUnsafeMutablePointer(to: &srcAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    recvfrom(fd, &buf, buf.count, 0, saPtr, &srcLen)
                }
            }
            if n < ProtocolConstants.headerSize + ProtocolConstants.aeadTagSize {
                if n < 0 && errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR {
                    break
                }
                continue
            }

            let (srcIp, srcPort) = Self.extractEndpoint(from: &srcAddr, len: srcLen)
            guard srcIp == expectedIp && srcPort == expectedPort else { continue }

            let pkt = Data(buf[0..<n])
            guard let hdr = try? PacketHeader.decode(from: pkt),
                  (hdr.flags & ProtocolConstants.flagEncrypted) != 0,
                  let key else {
                continue
            }

            let aad = pkt.prefix(ProtocolConstants.headerSize)
            let ct = Data(pkt.dropFirst(ProtocolConstants.headerSize))
            guard let nonce = try? CryptoEngine.buildNonce(direction: .hostToPhone, sequence: hdr.sequence),
                  let payload = try? CryptoEngine.decrypt(key: key, nonce: nonce, ciphertextWithTag: ct, aad: aad),
                  payload.count == Int(hdr.payloadLen) else {
                continue
            }

            stateLock.lock()
            let accepted = sessionGen == gen && rxReplay.checkAndAccept(hdr.sequence)
            stateLock.unlock()
            guard accepted else { continue }

            if hdr.channel == .control {
                switch hdr.msgType {
                case ControlMsg.disconnect:
                    stopSession(sendNotice: false)
                    DispatchQueue.main.async { [weak self] in
                        self?.onHostDisconnected?("Host ended the session")
                    }
                    return
                case ControlMsg.clockSyncPong:
                    if let pong = try? ClockSyncPong.decode(from: payload) {
                        let t4 = nowUs()
                        let rttMs = Double(pong.computeRttUs(t4: t4)) / 1000.0
                        DispatchQueue.main.async { [weak self] in
                            self?.onRttSample?(rttMs)
                        }
                    }
                case ControlMsg.versionInfo:
                    if !payload.isEmpty, payload.count <= 32,
                       let ver = String(data: payload, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                       !ver.isEmpty {
                        DispatchQueue.main.async { [weak self] in
                            self?.onHostVersionReceived?(ver)
                        }
                    }
                default:
                    break
                }
            }
        }
    }

    private func nowUs() -> UInt64 {
        (DispatchTime.now().uptimeNanoseconds - startTimeNs) / 1000
    }

    private func registerHandshakeFd(_ fd: Int32, gen: UInt64) {
        stateLock.lock()
        let ok = handshakeGen == gen
        if ok {
            activeHandshakeFd = fd
        }
        stateLock.unlock()
        if !ok {
            close(fd)
        }
    }

    private func unregisterAndCloseHandshakeFd(_ fd: Int32) {
        stateLock.lock()
        if activeHandshakeFd == fd {
            activeHandshakeFd = -1
        }
        stateLock.unlock()
        close(fd)
    }

    private func sendTcpFrame(fd: Int32, msgType: UInt8, seq: UInt64, payload: Data, deadline: Date) throws {
        let hdr = PacketHeader(
            channel: .control,
            msgType: msgType,
            flags: 0,
            sequence: seq,
            timestampUs: nowUs(),
            payloadLen: UInt16(payload.count)
        ).encode()
        var frame = Data(capacity: 4 + hdr.count + payload.count)
        frame.appendBigEndian(UInt32(hdr.count + payload.count))
        frame.append(hdr)
        frame.append(payload)
        try Self.writeAll(fd: fd, data: frame, deadline: deadline)
    }

    private func readTcpFrame(fd: Int32, deadline: Date) throws -> Data {
        let lenData = try Self.readExact(fd: fd, count: 4, deadline: deadline)
        let frameLen = Int(lenData.readBigEndian(at: 0) as UInt32)
        guard (ProtocolConstants.headerSize...65_536).contains(frameLen) else {
            throw SessionError.protocolError("Invalid TCP frame size: \(frameLen)")
        }
        return try Self.readExact(fd: fd, count: frameLen, deadline: deadline)
    }

    private static func connectTcp(host: String, port: UInt16, deadline: Date) throws -> (Int32, sockaddr_storage, socklen_t, String) {
        var hints = addrinfo()
        hints.ai_socktype = SOCK_STREAM
        hints.ai_family = AF_UNSPEC
        var res: UnsafeMutablePointer<addrinfo>?
        let portStr = String(port)
        let gaiRc = getaddrinfo(host, portStr, &hints, &res)
        guard gaiRc == 0, let first = res else {
            throw SessionError.invalidAddress
        }
        defer { freeaddrinfo(res) }

        var lastError = "Unable to connect to \(host):\(port)"
        var ptr: UnsafeMutablePointer<addrinfo>? = first
        while let info = ptr {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { throw SessionError.timeout }
            let timeoutMs = Int32(min(remaining, handshakeTimeoutSec) * 1000)

            let fd = socket(info.pointee.ai_family, info.pointee.ai_socktype, info.pointee.ai_protocol)
            if fd >= 0 {
                var noDelay: Int32 = 1
                setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &noDelay, socklen_t(MemoryLayout<Int32>.size))
                var noSigPipe: Int32 = 1
                setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

                let oldFlags = fcntl(fd, F_GETFL, 0)
                _ = fcntl(fd, F_SETFL, oldFlags | O_NONBLOCK)

                let rc = Darwin.connect(fd, info.pointee.ai_addr, info.pointee.ai_addrlen)
                var connected = rc == 0
                if !connected && errno == EINPROGRESS {
                    var pfd = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    let pollRc = poll(&pfd, 1, max(100, timeoutMs))
                    if pollRc > 0 && (pfd.revents & Int16(POLLOUT)) != 0 {
                        var soErr: Int32 = 0
                        var len = socklen_t(MemoryLayout<Int32>.size)
                        getsockopt(fd, SOL_SOCKET, SO_ERROR, &soErr, &len)
                        connected = soErr == 0
                        if !connected {
                            lastError = String(cString: strerror(soErr))
                        }
                    } else if pollRc == 0 {
                        lastError = "Connection timed out"
                    }
                } else if !connected {
                    lastError = String(cString: strerror(errno))
                }

                if connected {
                    _ = fcntl(fd, F_SETFL, oldFlags)
                    var storage = sockaddr_storage()
                    let copyLen = min(Int(info.pointee.ai_addrlen), MemoryLayout<sockaddr_storage>.size)
                    withUnsafeMutableBytes(of: &storage) { dest in
                        let src = UnsafeRawBufferPointer(start: info.pointee.ai_addr, count: copyLen)
                        dest.copyMemory(from: src)
                    }
                    let storageLen = socklen_t(copyLen)
                    var (resolvedIp, _) = extractEndpoint(from: &storage, len: storageLen)
                    if resolvedIp.isEmpty { resolvedIp = host }
                    return (fd, storage, storageLen, resolvedIp)
                }
                close(fd)
            }
            ptr = info.pointee.ai_next
        }
        throw SessionError.connectionFailed(lastError)
    }

    private static func applySocketTimeout(fd: Int32, deadline: Date) throws {
        let remaining = deadline.timeIntervalSinceNow
        if remaining <= 0 { throw SessionError.timeout }
        let clamped = min(remaining, handshakeTimeoutSec)
        let sec = Int(clamped)
        let usec = Int32((clamped - Double(sec)) * 1_000_000)
        var tv = timeval(tv_sec: sec, tv_usec: usec)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    }

    private static func writeAll(fd: Int32, data: Data, deadline: Date) throws {
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var written = 0
            while written < data.count {
                try applySocketTimeout(fd: fd, deadline: deadline)
                let n = Darwin.send(fd, base.advanced(by: written), data.count - written, 0)
                if n <= 0 {
                    if n < 0 && errno == EINTR { continue }
                    throw SessionError.connectionFailed("Send failed")
                }
                written += n
            }
        }
    }

    private static func readExact(fd: Int32, count: Int, deadline: Date) throws -> Data {
        var buf = [UInt8](repeating: 0, count: count)
        var offset = 0
        while offset < count {
            try applySocketTimeout(fd: fd, deadline: deadline)
            let n = buf.withUnsafeMutableBytes { raw in
                Darwin.recv(fd, raw.baseAddress!.advanced(by: offset), count - offset, 0)
            }
            if n <= 0 {
                if n < 0 && errno == EINTR { continue }
                throw SessionError.connectionFailed(n == 0 ? "Host closed connection" : "Receive timed out")
            }
            offset += n
        }
        return Data(buf)
    }

    private static func sendUdpRaw(fd: Int32, wire: Data, addr: sockaddr_storage, addrLen: socklen_t) {
        var addrCopy = addr
        _ = wire.withUnsafeBytes { raw in
            withUnsafePointer(to: &addrCopy) { saPtr in
                saPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    sendto(fd, raw.baseAddress, wire.count, 0, sa, addrLen)
                }
            }
        }
    }

    private static func extractEndpoint(from storage: inout sockaddr_storage, len: socklen_t) -> (String, UInt16) {
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        var serv = [CChar](repeating: 0, count: Int(NI_MAXSERV))
        let rc = withUnsafePointer(to: &storage) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                getnameinfo(sa, len, &host, socklen_t(host.count), &serv, socklen_t(serv.count), NI_NUMERICHOST | NI_NUMERICSERV)
            }
        }
        guard rc == 0 else { return ("", 0) }
        let ip = String(cString: host).split(separator: "%").first.map(String.init) ?? ""
        let port = UInt16(String(cString: serv)) ?? 0
        return (ip, port)
    }

    @MainActor
    private static func currentDeviceNameBytes() -> Data {
        let raw = UIDevice.current.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        let clean = QrPairingParser.sanitizeName(raw.isEmpty ? fallback : raw)
        var bytes = Data(clean.utf8)
        if bytes.count > maxDeviceNameBytes {
            bytes = Data(bytes.prefix(maxDeviceNameBytes))
        }
        return bytes
    }
}
