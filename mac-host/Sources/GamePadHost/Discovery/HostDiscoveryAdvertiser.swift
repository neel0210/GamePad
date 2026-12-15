import AppKit
import CoreImage
import CryptoKit
import Darwin
import Foundation
import Network

public final class HostDiscoveryAdvertiser: NSObject, ObservableObject {
    public static let bonjourServiceType = "_gamepad._tcp"
    private static let pairingTtlSeconds: TimeInterval = 300
    /// Failed verifications allowed in one pairing opening before pairing
    /// closes until the user reopens it from the UI.
    private static let maxPairFailuresPerOpening = 5
    private static let maxPairFailuresPerIp = 5
    private static let maxReauthFailuresPerIp = 5
    /// Generous: reauth failures must not let an unauthenticated sender
    /// block known devices; the per-IP budget is the tight one.
    private static let maxReauthFailuresGlobal = 50
    private static let authFailureWindowSeconds: TimeInterval = 120
    /// Escalating lockout ladder: 30s -> 5m -> 1h (level resets on success).
    private static let lockoutLadderSeconds: [TimeInterval] = [30, 300, 3600]

    /// Failure-only rate limiter: requests are never counted at arrival,
    /// only failed verifications, so unauthenticated volume alone cannot
    /// rotate secrets or lock out legitimate devices.
    private struct FailureLimiter {
        var failures: [Date] = []
        var lockedUntil: Date?
        var lockoutLevel = 0

        mutating func isLocked(now: Date) -> Bool {
            guard let until = lockedUntil else { return false }
            if now < until { return true }
            lockedUntil = nil
            return false
        }

        /// Returns true when this failure exhausts `budget` and starts a lockout.
        mutating func noteFailure(now: Date, budget: Int) -> Bool {
            failures.removeAll {
                now.timeIntervalSince($0) >= HostDiscoveryAdvertiser.authFailureWindowSeconds
            }
            failures.append(now)
            guard failures.count >= budget else { return false }
            let ladder = HostDiscoveryAdvertiser.lockoutLadderSeconds
            lockedUntil = now.addingTimeInterval(ladder[min(lockoutLevel, ladder.count - 1)])
            lockoutLevel += 1
            failures.removeAll()
            return true
        }

        mutating func reset() {
            failures.removeAll()
            lockedUntil = nil
            lockoutLevel = 0
        }
    }
    private static let maxConcurrentTcp = 4
    private static let maxClipboardBytes = 4096

    @Published public private(set) var isBonjourAdvertising = false
    @Published public private(set) var currentPin: String = ""
    @Published public private(set) var qrImage: NSImage?
    @Published public private(set) var qrPayload: String = ""
    @Published public private(set) var lanIp: String = "127.0.0.1"
    @Published public private(set) var listeningPort: UInt16 = 47890

    public var trustedDeviceLookup: ((String) -> TrustedDevice?)?
    public var onPaired: ((_ deviceId: String, _ deviceName: String, _ peerIp: String, _ rootPsk: Data?) -> Void)?
    public var onGamepadInput: ((GamepadState, UInt64, String, UInt16) -> Void)?
    public var onMouseInput: ((UInt8, UInt8, Int16, Int16, Int16, Int16, String, UInt16) -> Void)?
    public var onClockPing: ((String, UInt16) -> Void)?
    public var onClipboardSync: ((String) -> Void)?
    public var onPeerDisconnected: (() -> Void)?
    public var onDecryptError: ((String) -> Void)?
    public var onPeerVersion: ((String) -> Void)?
    public var onNetworkHealthChanged: ((_ bonjourReady: Bool, _ udpBound: Bool, _ issue: String?) -> Void)?
    public var localAppVersion: String = "0.21"

    public override init() {
        super.init()
        let hostIdKey = "gamepad.host.id.v2"
        if let existing = UserDefaults.standard.data(forKey: hostIdKey), existing.count == 16 {
            hostId = existing
        } else {
            let fresh = CryptoEngine.randomBytes(16)
            UserDefaults.standard.set(fresh, forKey: hostIdKey)
            hostId = fresh
        }
        regeneratePairingCode(openPairing: false)
    }

    private var tcpListener: NWListener?
    private let netQueue = DispatchQueue(label: "com.gamepad.host.net", qos: .userInitiated)
    private let udpQueue = DispatchQueue(label: "com.gamepad.host.udp", qos: .userInteractive)
    private let stateLock = NSLock()
    private var hostId = Data(count: 16)
    private var activePin: String = ""
    private var activeQrSecret = Data(count: 16)
    private var pairingOpen: Bool = false
    @Published public private(set) var isPairingOpen: Bool = false
    private var pairingIssuedAt = Date()
    private var pairingLimiter = FailureLimiter()
    private var pairingFailuresByIp: [String: FailureLimiter] = [:]
    private var pairingOpeningFailures = 0
    private var reauthLimiter = FailureLimiter()
    private var reauthFailuresByIp: [String: FailureLimiter] = [:]

    // Call with stateLock held.
    private func ipLimiterLocked(_ map: inout [String: FailureLimiter], ip: String, now: Date) -> Bool {
        guard var limiter = map[ip] else { return false }
        let locked = limiter.isLocked(now: now)
        map[ip] = limiter
        return locked
    }

    // Call with stateLock held.
    private func noteIpFailure(
        _ map: inout [String: FailureLimiter], ip: String, now: Date, budget: Int
    ) {
        if map.count > 512 {
            map = map.filter { _, limiter in
                var copy = limiter
                return copy.isLocked(now: now)
            }
        }
        var limiter = map[ip] ?? FailureLimiter()
        _ = limiter.noteFailure(now: now, budget: budget)
        map[ip] = limiter
    }
    private var concurrentTcpCount: Int = 0

    private var activeKc2h: SymmetricKey?
    private var activeKh2c: SymmetricKey?
    private var pairedDeviceId: String?
    private var pairedPeerIp: String?
    private var replayWindow = ReplayWindow()
    private var h2cTxSeq: UInt64 = 0
    private var udpSocketFd: Int32 = -1
    private var udpRunning = false
    private var bonjourReadyState = false
    private var lastPeerAddrData: Data?
    private var lastHostName: String = Host.current().localizedName ?? "Mac"
    private let startTimeNs = DispatchTime.now().uptimeNanoseconds

    public func setPairingOpen(_ open: Bool) {
        stateLock.lock()
        pairingOpen = open
        stateLock.unlock()
        DispatchQueue.main.async { self.isPairingOpen = open }
    }

    public func start(port: UInt16 = 47890, hostName: String = Host.current().localizedName ?? "Mac") {
        stop()
        lastHostName = hostName
        regeneratePairingCode(hostName: hostName, openPairing: false)
        startBonjour(port: port, hostName: hostName)
        startUdpServer(port: port)
    }

    public func stop() {
        tcpListener?.cancel()
        tcpListener = nil
        DispatchQueue.main.async {
            self.isBonjourAdvertising = false
        }
        stopUdpServer()
        clearSessionKey()
    }

    public func clearSessionKey() {
        stateLock.lock()
        activeKc2h = nil
        activeKh2c = nil
        pairedDeviceId = nil
        pairedPeerIp = nil
        lastPeerAddrData = nil
        replayWindow = ReplayWindow()
        h2cTxSeq = 0
        stateLock.unlock()
    }

    public func activeSessionMatches(deviceId: String) -> Bool {
        stateLock.lock()
        let matches = pairedDeviceId == deviceId && activeKc2h != nil
        stateLock.unlock()
        return matches
    }

    public func sendDisconnectNotice() {
        stateLock.lock()
        let fd = udpSocketFd
        let key = activeKh2c
        let peerData = lastPeerAddrData
        guard key != nil else {
            stateLock.unlock()
            return
        }
        h2cTxSeq &+= 1
        let seq = h2cTxSeq
        stateLock.unlock()

        guard let key, fd >= 0, let peerData, peerData.count == MemoryLayout<sockaddr_storage>.size else { return }
        let ts = (DispatchTime.now().uptimeNanoseconds - startTimeNs) / 1000
        let hdr = PacketHeader(
            channel: .control,
            msgType: ControlMsg.disconnect,
            flags: ProtocolConstants.flagEncrypted,
            sequence: seq,
            timestampUs: ts,
            payloadLen: 0
        ).encode()
        var wire = Data(capacity: 48)
        wire.append(hdr)
        guard let nonce = try? CryptoEngine.buildNonce(direction: .macToPhone, sequence: seq),
              let sealed = try? CryptoEngine.encrypt(key: key, nonce: nonce, plaintext: Data(), aad: hdr) else {
            return
        }
        wire.append(sealed)
        let addrLen = peerData.withUnsafeBytes { raw -> socklen_t in
            guard let ss = raw.bindMemory(to: sockaddr_storage.self).baseAddress else { return 0 }
            return socklen_t(ss.pointee.ss_len)
        }
        guard addrLen > 0 else { return }
        for _ in 0..<3 {
            _ = wire.withUnsafeBytes { rawWire in
                peerData.withUnsafeBytes { rawAddr in
                    guard let sa = rawAddr.bindMemory(to: sockaddr.self).baseAddress else { return -1 }
                    return sendto(fd, rawWire.baseAddress, wire.count, 0, sa, addrLen)
                }
            }
        }
    }

    public func regeneratePairingCode(
        hostName: String = Host.current().localizedName ?? "Mac",
        openPairing: Bool = false
    ) {
        let pin = String(format: "%06d", Int.random(in: 0...999_999))
        let qrSecret = CryptoEngine.randomBytes(16)
        let secretHex = qrSecret.map { String(format: "%02x", $0) }.joined()
        let localIp = Self.localWifiIpv4() ?? "127.0.0.1"
        stateLock.lock()
        lastHostName = hostName
        activePin = pin
        activeQrSecret = qrSecret
        pairingIssuedAt = Date()
        pairingOpen = openPairing
        if openPairing {
            pairingOpeningFailures = 0
        }
        stateLock.unlock()
        DispatchQueue.main.async {
            self.isPairingOpen = openPairing
            self.currentPin = pin
            self.lanIp = localIp
            let encodedName = hostName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "Mac"
            let port = self.listeningPort == 0 ? 47890 : self.listeningPort
            let payload = "gamepad://pair?v=2&name=\(encodedName)&host=\(localIp)&port=\(port)&secret=\(secretHex)"
            self.qrPayload = payload
            self.qrImage = Self.generateQRCode(from: payload)
        }
    }

    public static func localWifiIpv4() -> String? {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return nil }
        defer { freeifaddrs(ifaddr) }
        var fallback: String?
        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let iface = ptr.pointee
            guard let sa = iface.ifa_addr else { continue }
            if sa.pointee.sa_family == UInt8(AF_INET) {
                let name = String(cString: iface.ifa_name)
                if name == "lo0" { continue }
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                getnameinfo(sa, socklen_t(sa.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
                let ip = String(cString: hostname)
                if name == "en0" || name == "en1" {
                    return ip
                }
                if fallback == nil && !ip.hasPrefix("169.254.") {
                    fallback = ip
                }
            }
        }
        return fallback
    }

    private func startBonjour(port: UInt16, hostName: String) {
        do {
            let nwPort = NWEndpoint.Port(rawValue: port) ?? .any
            let tcpOptions = NWProtocolTCP.Options()
            tcpOptions.noDelay = true
            let tcpParams = NWParameters(tls: nil, tcp: tcpOptions)
            let listener = try NWListener(using: tcpParams, on: nwPort)
            listener.service = NWListener.Service(name: hostName, type: Self.bonjourServiceType)
            listener.stateUpdateHandler = { [weak self] state in
                DispatchQueue.main.async {
                    guard let self else { return }
                    let udpOk = self.isUdpBoundNow()
                    switch state {
                    case .ready:
                        self.stateLock.lock()
                        self.bonjourReadyState = true
                        self.stateLock.unlock()
                        self.isBonjourAdvertising = true
                        self.listeningPort = listener.port?.rawValue ?? port
                        self.onNetworkHealthChanged?(true, udpOk, nil)
                        self.setupAdbUsbBridge(silent: true)
                        self.startUsbAutoBridgeTimer()
                    case .waiting(let err):
                        self.stateLock.lock()
                        self.bonjourReadyState = false
                        self.stateLock.unlock()
                        self.isBonjourAdvertising = false
                        let desc = err.localizedDescription
                        let isDenied = desc.contains("65555") || desc.localizedCaseInsensitiveContains("policy") || desc.localizedCaseInsensitiveContains("not permitted")
                        let issue = isDenied
                            ? "Local Network permission denied — enable in System Settings"
                            : "Network listener waiting: \(desc)"
                        self.onNetworkHealthChanged?(false, udpOk, issue)
                    case .failed(let err):
                        self.stateLock.lock()
                        self.bonjourReadyState = false
                        self.stateLock.unlock()
                        self.isBonjourAdvertising = false
                        self.onNetworkHealthChanged?(false, udpOk, "Bonjour/TCP listener failed: \(err.localizedDescription)")
                    case .cancelled:
                        self.stateLock.lock()
                        self.bonjourReadyState = false
                        self.stateLock.unlock()
                        self.isBonjourAdvertising = false
                    default:
                        break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                self?.handleTcpConnection(connection)
            }
            listener.start(queue: netQueue)
            tcpListener = listener
        } catch {
            HostLogger.shared.log("Bonjour start failed: \(error.localizedDescription)", level: .error)
            DispatchQueue.main.async {
                self.isBonjourAdvertising = false
            }
        }
    }

    /// The host only ever serves the local network: reject TCP/UDP sources
    /// that are not private, link-local, or loopback before any parsing,
    /// decryption, or rate-limit accounting.
    static func isPrivateOrLoopbackSource(_ ip: String) -> Bool {
        let host = ip.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        let v4 = host.split(separator: ".")
        if v4.count == 4 {
            let octets = v4.map { Int($0) }
            guard octets.allSatisfy({ $0 != nil && (0...255).contains($0!) }) else { return false }
            let a = octets[0]!, b = octets[1]!
            return a == 127 || a == 10
                || (a == 172 && (16...31).contains(b))
                || (a == 192 && b == 168)
                || (a == 169 && b == 254)
        }
        if host.contains(":") {
            if host == "::1" { return true }
            if host.hasPrefix("::ffff:") {
                return isPrivateOrLoopbackSource(String(host.dropFirst("::ffff:".count)))
            }
            guard let first = UInt16(host.split(separator: ":").first ?? "", radix: 16) else {
                return false
            }
            return (first & 0xFE00) == 0xFC00 || (first & 0xFFC0) == 0xFE80
        }
        return false
    }

    private func handleTcpConnection(_ connection: NWConnection) {
        stateLock.lock()
        if concurrentTcpCount >= Self.maxConcurrentTcp {
            stateLock.unlock()
            connection.cancel()
            return
        }
        concurrentTcpCount += 1
        stateLock.unlock()

        let peerIp: String = {
            if case let .hostPort(host, _) = connection.endpoint {
                return "\(host)".split(separator: "%").first.map(String.init) ?? "peer"
            }
            return "peer"
        }()

        guard Self.isPrivateOrLoopbackSource(peerIp) else {
            stateLock.lock()
            if concurrentTcpCount > 0 { concurrentTcpCount -= 1 }
            stateLock.unlock()
            connection.cancel()
            return
        }

        var slotReleased = false
        let releaseSlot = { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            if !slotReleased {
                slotReleased = true
                if self.concurrentTcpCount > 0 {
                    self.concurrentTcpCount -= 1
                }
            }
            self.stateLock.unlock()
        }

        let timeoutWork = DispatchWorkItem { [weak connection] in
            connection?.cancel()
        }
        netQueue.asyncAfter(deadline: .now() + 5.0, execute: timeoutWork)

        let finishConn = {
            timeoutWork.cancel()
            connection.cancel()
            releaseSlot()
        }

        connection.start(queue: netQueue)
        readTcpFrame(connection) { [weak self] req in
            guard let self, let req, let hdr = try? PacketHeader.decode(from: req) else {
                finishConn()
                return
            }
            if (hdr.flags & ProtocolConstants.flagEncrypted) != 0 {
                timeoutWork.cancel()
                self.handleTcpUsbTunnel(connection, firstFrame: req, peerIp: peerIp, finish: finishConn)
                return
            }
            guard hdr.channel == .control else {
                finishConn()
                return
            }
            switch hdr.msgType {
            case ControlMsg.pairRequest:
                self.handlePakePairing(connection, req: req, peerIp: peerIp, finish: finishConn)
            case ControlMsg.sessionHello:
                self.handleSessionHello(connection, req: req, peerIp: peerIp, finish: finishConn)
            default:
                finishConn()
            }
        }
    }

    private func handleTcpUsbTunnel(_ conn: NWConnection, firstFrame: Data, peerIp: String, finish: @escaping () -> Void) {
        if !processEncryptedTcpFrame(firstFrame, conn: conn, peerIp: peerIp) {
            finish()
            return
        }
        func readNext() {
            readTcpFrame(conn) { [weak self] frame in
                guard let self, let frame else {
                    finish()
                    return
                }
                if self.processEncryptedTcpFrame(frame, conn: conn, peerIp: peerIp) {
                    readNext()
                } else {
                    finish()
                }
            }
        }
        readNext()
    }

    private func processEncryptedTcpFrame(_ pktData: Data, conn: NWConnection, peerIp: String) -> Bool {
        guard pktData.count >= ProtocolConstants.headerSize + ProtocolConstants.aeadTagSize,
              let hdr = try? PacketHeader.decode(from: pktData) else {
            return true
        }
        stateLock.lock()
        let kIn = activeKc2h
        let kOut = activeKh2c
        let expectedIp = pairedPeerIp
        stateLock.unlock()

        let isEnc = (hdr.flags & ProtocolConstants.flagEncrypted) != 0
        let isLoopback = peerIp == "127.0.0.1" || peerIp == "::1" || peerIp == "::ffff:127.0.0.1"
        guard isEnc, let kIn, let expectedIp, (peerIp == expectedIp || isLoopback) else {
            onDecryptError?(peerIp)
            return kIn != nil
        }
        let aad = pktData.prefix(ProtocolConstants.headerSize)
        let ct = pktData.dropFirst(ProtocolConstants.headerSize)
        guard let nonce = try? CryptoEngine.buildNonce(direction: .phoneToMac, sequence: hdr.sequence),
              let payload = try? CryptoEngine.decrypt(key: kIn, nonce: nonce, ciphertextWithTag: Data(ct), aad: aad) else {
            onDecryptError?(peerIp)
            return true
        }
        stateLock.lock()
        let accepted = activeKc2h != nil && replayWindow.checkAndAccept(hdr.sequence)
        stateLock.unlock()
        guard accepted else {
            onDecryptError?(peerIp)
            return true
        }

        if hdr.channel == .input {
            if hdr.msgType == InputMsg.gamepadState, let gp = try? GamepadState.decode(from: payload) {
                onGamepadInput?(gp, hdr.sequence, peerIp, 0)
            } else if hdr.msgType == InputMsg.mouseEvent, payload.count >= 10 {
                let action = payload[0]
                let button = payload[1]
                let dx = Int16(bitPattern: payload.readBigEndian(at: 2))
                let dy = Int16(bitPattern: payload.readBigEndian(at: 4))
                let sx = Int16(bitPattern: payload.readBigEndian(at: 6))
                let sy = Int16(bitPattern: payload.readBigEndian(at: 8))
                onMouseInput?(action, button, dx, dy, sx, sy, peerIp, 0)
            }
        } else if hdr.channel == .control && hdr.msgType == ControlMsg.disconnect {
            onPeerDisconnected?()
            return false
        } else if hdr.channel == .control && hdr.msgType == ControlMsg.clipboardSync && !payload.isEmpty {
            if payload.count <= Self.maxClipboardBytes, let text = String(data: payload, encoding: .utf8) {
                onClipboardSync?(text)
            }
        } else if hdr.channel == .control && hdr.msgType == ControlMsg.versionInfo && !payload.isEmpty && payload.count <= 32 {
            if let peerVer = String(data: payload, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !peerVer.isEmpty {
                onPeerVersion?(peerVer)
            }
            if let kOut, let replyPayload = localAppVersion.data(using: .utf8), !replyPayload.isEmpty {
                let ts = (DispatchTime.now().uptimeNanoseconds - startTimeNs) / 1000
                sendEncryptedTcpControl(conn: conn, msgType: ControlMsg.versionInfo, payload: replyPayload, ts: ts, key: kOut)
            }
        } else if hdr.channel == .control && hdr.msgType == ControlMsg.clockSyncPing && payload.count >= 8 {
            onClockPing?(peerIp, 0)
            if let kOut {
                let t1: UInt64 = payload.readBigEndian(at: 0)
                let t2 = (DispatchTime.now().uptimeNanoseconds - startTimeNs) / 1000
                let t3 = (DispatchTime.now().uptimeNanoseconds - startTimeNs) / 1000
                let pong = ClockSyncPong(t1: t1, t2: t2, t3: t3).encode()
                sendEncryptedTcpControl(conn: conn, msgType: ControlMsg.clockSyncPong, payload: pong, ts: t3, key: kOut)
            }
        }
        return true
    }

    private func sendEncryptedTcpControl(
        conn: NWConnection,
        msgType: UInt8,
        payload: Data,
        ts: UInt64,
        key: SymmetricKey
    ) {
        stateLock.lock()
        h2cTxSeq &+= 1
        let seq = h2cTxSeq
        stateLock.unlock()
        let hdr = PacketHeader(
            channel: .control,
            msgType: msgType,
            flags: ProtocolConstants.flagEncrypted,
            sequence: seq,
            timestampUs: ts,
            payloadLen: UInt16(payload.count)
        ).encode()
        if let txNonce = try? CryptoEngine.buildNonce(direction: .macToPhone, sequence: seq),
           let sealed = try? CryptoEngine.encrypt(key: key, nonce: txNonce, plaintext: payload, aad: hdr) {
            writeTcpFrame(conn, header: hdr, payload: sealed) { _ in }
        }
    }

    private var usbTimer: DispatchSourceTimer?

    private func startUsbAutoBridgeTimer() {
        usbTimer?.cancel()
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
        t.schedule(deadline: .now() + 5.0, repeating: 5.0)
        t.setEventHandler { [weak self] in
            guard let self else { return }
            self.stateLock.lock()
            let hasSession = self.activeKc2h != nil
            self.stateLock.unlock()
            if !hasSession {
                self.setupAdbUsbBridge(silent: true)
            }
        }
        t.resume()
        usbTimer = t
    }

    public func setupAdbUsbBridge(silent: Bool = false, completion: ((Result<String, Error>) -> Void)? = nil) {
        let port = listeningPort == 0 ? UInt16(47890) : listeningPort
        DispatchQueue.global(qos: .userInitiated).async {
            let candidates = [
                "/opt/homebrew/bin/adb",
                "/usr/local/bin/adb",
                FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Android/sdk/platform-tools/adb").path
            ]
            let spec = "tcp:\(port)"
            for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: path)
                proc.arguments = ["reverse", spec, spec]
                let errPipe = Pipe()
                proc.standardOutput = FileHandle.nullDevice
                proc.standardError = errPipe
                do {
                    try proc.run()
                    proc.waitUntilExit()
                    if proc.terminationStatus == 0 {
                        let msg = "USB ADB tunnel ready (127.0.0.1:\(port))"
                        if !silent { HostLogger.shared.log(msg) }
                        completion?(.success(msg))
                        return
                    }
                    let errStr = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? "No USB Android device detected"
                    let err = NSError(domain: "USB", code: Int(proc.terminationStatus), userInfo: [NSLocalizedDescriptionKey: errStr.isEmpty ? "No USB Android device detected (enable USB debugging)" : errStr])
                    if !silent { HostLogger.shared.log("ADB reverse failed: \(err.localizedDescription)", level: .warn) }
                    completion?(.failure(err))
                    return
                } catch {
                    completion?(.failure(error))
                    return
                }
            }
            let err = NSError(domain: "USB", code: 127, userInfo: [NSLocalizedDescriptionKey: "adb not found (brew install android-platform-tools)"])
            if !silent { HostLogger.shared.log(err.localizedDescription, level: .warn) }
            completion?(.failure(err))
        }
    }

    private func sendPairResult(_ conn: NWConnection, status: UInt8, extra: Data = Data(), completion: @escaping () -> Void) {
        var payload = Data([status])
        payload.append(extra)
        let hdr = PacketHeader(
            channel: .control,
            msgType: ControlMsg.pairResult,
            flags: 0,
            sequence: 2,
            timestampUs: 0,
            payloadLen: UInt16(payload.count)
        ).encode()
        writeTcpFrame(conn, header: hdr, payload: payload) { _ in
            completion()
        }
    }

    private func handlePakePairing(_ conn: NWConnection, req: Data, peerIp: String, finish: @escaping () -> Void) {
        let base = ProtocolConstants.headerSize
        // Payload: auth_mode(1) || client_nonce(16) || pA(65) || name_len(2) || name
        guard req.count >= base + 84 else {
            finish()
            return
        }
        let authMode = req[base]
        guard authMode == 0x00 || authMode == 0x01 else {
            sendPairResult(conn, status: 1, completion: finish)
            return
        }
        let clientNonce = req.subdata(in: (base + 1)..<(base + 17))
        let pA = req.subdata(in: (base + 17)..<(base + 82))
        let deviceName = Self.parseDeviceName(from: req, offset: base + 82)

        let isLoopbackUsb = peerIp == "127.0.0.1" || peerIp == "::1" || peerIp == "::ffff:127.0.0.1"
        stateLock.lock()
        let isOpen = pairingOpen
        let expired = Date().timeIntervalSince(pairingIssuedAt) > Self.pairingTtlSeconds
        if !isOpen && !isLoopbackUsb {
            stateLock.unlock()
            sendPairResult(conn, status: 3, completion: finish)
            HostLogger.shared.log("Rejected pairing from \(peerIp) (pairing closed)", level: .warn)
            return
        }
        if expired && !isLoopbackUsb {
            stateLock.unlock()
            regeneratePairingCode(hostName: lastHostName, openPairing: false)
            sendPairResult(conn, status: 1, completion: finish)
            HostLogger.shared.log("Pairing code expired — pairing closed, rotated PIN/QR", level: .warn)
            return
        }

        let now = Date()
        if !isLoopbackUsb
            && (pairingLimiter.isLocked(now: now)
                || ipLimiterLocked(&pairingFailuresByIp, ip: peerIp, now: now)) {
            stateLock.unlock()
            sendPairResult(conn, status: 1, completion: finish)
            HostLogger.shared.log("Pairing rate-limited for \(peerIp)", level: .warn)
            return
        }

        let secretData = authMode == 0x01 ? activeQrSecret : Data(activePin.utf8)
        let hId = hostId
        stateLock.unlock()

        let w = CryptoEngine.deriveSpake2W(secret: secretData, authMode: authMode)
        guard let spakeOut = try? CryptoEngine.spake2HostRespond(w: w, pA: pA) else {
            sendPairResult(conn, status: 1, completion: finish)
            return
        }
        let hostNonce = CryptoEngine.randomBytes(16)
        var chPayload = Data(capacity: 16 + spakeOut.pB.count)
        chPayload.append(hostNonce)
        chPayload.append(spakeOut.pB)
        let chHdr = PacketHeader(
            channel: .control,
            msgType: ControlMsg.pairChallenge,
            flags: 0,
            sequence: 1,
            timestampUs: 0,
            payloadLen: UInt16(chPayload.count)
        ).encode()

        writeTcpFrame(conn, header: chHdr, payload: chPayload) { [weak self] okSend in
            guard let self, okSend else {
                finish()
                return
            }
            self.readTcpFrame(conn) { ver in
                guard let ver,
                      let verHdr = try? PacketHeader.decode(from: ver),
                      verHdr.msgType == ControlMsg.pairVerify,
                      ver.count >= ProtocolConstants.headerSize + 48 else {
                    finish()
                    return
                }
                let vBase = ProtocolConstants.headerSize
                let devIdData = ver.subdata(in: vBase..<(vBase + 16))
                let clientMac = ver.subdata(in: (vBase + 16)..<(vBase + 48))

                guard CryptoEngine.constantTimeEqual(clientMac, spakeOut.expectedClientMac) else {
                    self.stateLock.lock()
                    let failNow = Date()
                    self.pairingOpeningFailures += 1
                    let shouldRotate =
                        self.pairingOpeningFailures >= Self.maxPairFailuresPerOpening
                    _ = self.pairingLimiter.noteFailure(
                        now: failNow, budget: Self.maxPairFailuresPerOpening)
                    self.noteIpFailure(
                        &self.pairingFailuresByIp, ip: peerIp, now: failNow,
                        budget: Self.maxPairFailuresPerIp)
                    self.stateLock.unlock()
                    if shouldRotate {
                        self.regeneratePairingCode(hostName: self.lastHostName, openPairing: false)
                        HostLogger.shared.log("Too many wrong pairing attempts — pairing closed, rotated PIN/QR", level: .warn)
                    } else {
                        HostLogger.shared.log("Pairing rejected (bad code) from \(peerIp)", level: .warn)
                    }
                    self.sendPairResult(conn, status: 1, completion: finish)
                    return
                }

                let rootPsk = CryptoEngine.deriveRootPsk(
                    ke: spakeOut.ke,
                    clientNonce: clientNonce,
                    hostNonce: hostNonce,
                    deviceId: devIdData
                )
                let (kC2H, kH2C) = CryptoEngine.deriveDirectionalKeys(
                    rootPsk: rootPsk,
                    clientNonce: clientNonce,
                    hostNonce: hostNonce
                )
                let devIdHex = devIdData.map { String(format: "%02x", $0) }.joined()
                let resolvedName = deviceName ?? "Android (\(peerIp))"

                self.stateLock.lock()
                self.pairingLimiter.reset()
                self.pairingFailuresByIp.removeValue(forKey: peerIp)
                self.pairingOpeningFailures = 0
                self.activeKc2h = kC2H
                self.activeKh2c = kH2C
                self.pairedDeviceId = devIdHex
                self.pairedPeerIp = peerIp
                self.replayWindow = ReplayWindow()
                self.h2cTxSeq = 0
                self.lastPeerAddrData = nil
                self.stateLock.unlock()

                self.regeneratePairingCode(hostName: self.lastHostName, openPairing: false)
                let rootData = rootPsk.withUnsafeBytes { Data($0) }
                self.onPaired?(devIdHex, resolvedName, peerIp, rootData)

                var extra = Data(capacity: 16 + spakeOut.hostMac.count)
                extra.append(hId)
                extra.append(spakeOut.hostMac)
                self.sendPairResult(conn, status: 0, extra: extra, completion: finish)
            }
        }
    }

    private func handleSessionHello(_ conn: NWConnection, req: Data, peerIp: String, finish: @escaping () -> Void) {
        let now = Date()
        stateLock.lock()
        if reauthLimiter.isLocked(now: now)
            || ipLimiterLocked(&reauthFailuresByIp, ip: peerIp, now: now) {
            stateLock.unlock()
            HostLogger.shared.log("Re-auth rate-limited for \(peerIp)", level: .warn)
            sendPairResult(conn, status: 4, completion: finish)
            return
        }
        stateLock.unlock()

        let base = ProtocolConstants.headerSize
        guard req.count >= base + 34 else {
            finish()
            return
        }
        let devIdData = req.subdata(in: base..<(base + 16))
        let clientNonce = req.subdata(in: (base + 16)..<(base + 32))
        let deviceName = Self.parseDeviceName(from: req, offset: base + 32)
        let devIdHex = devIdData.map { String(format: "%02x", $0) }.joined()

        guard let trusted = trustedDeviceLookup?(devIdHex),
              let pskB64 = trusted.sessionKeyBase64,
              let pskData = Data(base64Encoded: pskB64),
              pskData.count == 32 else {
            stateLock.lock()
            noteIpFailure(
                &reauthFailuresByIp, ip: peerIp, now: Date(),
                budget: Self.maxReauthFailuresPerIp)
            stateLock.unlock()
            sendPairResult(conn, status: 2, completion: finish)
            return
        }
        let rootPsk = SymmetricKey(data: pskData)
        let hostNonce = CryptoEngine.randomBytes(16)
        let hostAuth = CryptoEngine.hmacSha256(
            key: rootPsk,
            label: "gamepad-v2-reauth-host",
            parts: [devIdData, clientNonce, hostNonce]
        )

        var chPayload = Data(capacity: 48)
        chPayload.append(hostNonce)
        chPayload.append(hostAuth)
        let chHdr = PacketHeader(
            channel: .control,
            msgType: ControlMsg.sessionChallenge,
            flags: 0,
            sequence: 1,
            timestampUs: 0,
            payloadLen: UInt16(chPayload.count)
        ).encode()

        writeTcpFrame(conn, header: chHdr, payload: chPayload) { [weak self] okSend in
            guard let self, okSend else {
                finish()
                return
            }
            self.readTcpFrame(conn) { fin in
                guard let fin,
                      let finHdr = try? PacketHeader.decode(from: fin),
                      finHdr.msgType == ControlMsg.sessionFinish,
                      fin.count >= ProtocolConstants.headerSize + 32 else {
                    finish()
                    return
                }
                let clientAuth = fin.subdata(in: ProtocolConstants.headerSize..<(ProtocolConstants.headerSize + 32))
                let expectedClient = CryptoEngine.hmacSha256(
                    key: rootPsk,
                    label: "gamepad-v2-reauth-client",
                    parts: [devIdData, clientNonce, hostNonce]
                )
                guard CryptoEngine.constantTimeEqual(clientAuth, expectedClient) else {
                    self.stateLock.lock()
                    let failNow = Date()
                    _ = self.reauthLimiter.noteFailure(
                        now: failNow, budget: Self.maxReauthFailuresGlobal)
                    self.noteIpFailure(
                        &self.reauthFailuresByIp, ip: peerIp, now: failNow,
                        budget: Self.maxReauthFailuresPerIp)
                    self.stateLock.unlock()
                    self.sendPairResult(conn, status: 2, completion: finish)
                    return
                }

                let (kC2H, kH2C) = CryptoEngine.deriveDirectionalKeys(
                    rootPsk: rootPsk,
                    clientNonce: clientNonce,
                    hostNonce: hostNonce
                )
                self.stateLock.lock()
                self.activeKc2h = kC2H
                self.activeKh2c = kH2C
                self.pairedDeviceId = devIdHex
                self.pairedPeerIp = peerIp
                self.replayWindow = ReplayWindow()
                self.h2cTxSeq = 0
                self.lastPeerAddrData = nil
                self.reauthFailuresByIp.removeValue(forKey: peerIp)
                self.pairingOpen = false
                DispatchQueue.main.async { self.isPairingOpen = false }
                let hId = self.hostId
                self.stateLock.unlock()

                let resolvedName = deviceName ?? trusted.name
                self.onPaired?(devIdHex, resolvedName, peerIp, nil)

                let ack = CryptoEngine.hmacSha256(
                    key: rootPsk,
                    label: "gamepad-v2-reauth-ack",
                    parts: [clientNonce, hostNonce]
                )
                var extra = Data(capacity: 48)
                extra.append(hId)
                extra.append(ack)
                self.sendPairResult(conn, status: 0, extra: extra, completion: finish)
            }
        }
    }

    private func readTcpFrame(_ conn: NWConnection, completion: @escaping (Data?) -> Void) {
        conn.receive(minimumIncompleteLength: 4, maximumLength: 4) { lenData, _, _, err in
            guard err == nil, let lenData, lenData.count == 4 else {
                completion(nil)
                return
            }
            let frameLen = Int(lenData.readBigEndian(at: 0) as UInt32)
            guard (ProtocolConstants.headerSize...65536).contains(frameLen) else {
                completion(nil)
                return
            }
            conn.receive(minimumIncompleteLength: frameLen, maximumLength: frameLen) { body, _, _, err2 in
                guard err2 == nil, let body, body.count == frameLen else {
                    completion(nil)
                    return
                }
                completion(body)
            }
        }
    }

    private func writeTcpFrame(_ conn: NWConnection, header: Data, payload: Data, completion: @escaping (Bool) -> Void) {
        var frame = Data(capacity: 4 + header.count + payload.count)
        frame.appendBigEndian(UInt32(header.count + payload.count))
        frame.append(header)
        frame.append(payload)
        conn.send(content: frame, completion: .contentProcessed { err in
            completion(err == nil)
        })
    }

    private func isBonjourReadyNow() -> Bool {
        stateLock.lock()
        let ok = bonjourReadyState
        stateLock.unlock()
        return ok
    }

    private func isUdpBoundNow() -> Bool {
        stateLock.lock()
        let bound = udpRunning && udpSocketFd >= 0
        stateLock.unlock()
        return bound
    }

    private func startUdpServer(port: UInt16) {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else {
            HostLogger.shared.log("UDP socket creation failed", level: .error)
            onNetworkHealthChanged?(isBonjourReadyNow(), false, "UDP socket creation failed (errno \(errno))")
            return
        }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr = in_addr(s_addr: INADDR_ANY)

        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0 else {
            let errCode = errno
            close(fd)
            HostLogger.shared.log("UDP bind error on port \(port) (errno \(errCode))", level: .error)
            let issue = errCode == EPERM
                ? "Local Network permission denied for UDP port \(port)"
                : "UDP port \(port) bind failed (errno \(errCode))"
            onNetworkHealthChanged?(isBonjourReadyNow(), false, issue)
            return
        }

        stateLock.lock()
        udpSocketFd = fd
        udpRunning = true
        let bonjourOk = bonjourReadyState
        stateLock.unlock()
        onNetworkHealthChanged?(bonjourOk, true, nil)

        udpQueue.async { [weak self] in
            self?.udpReceiveLoop(fd: fd)
        }
    }

    private func stopUdpServer() {
        stateLock.lock()
        udpRunning = false
        let fd = udpSocketFd
        udpSocketFd = -1
        stateLock.unlock()
        if fd >= 0 {
            close(fd)
        }
    }

    private func udpReceiveLoop(fd: Int32) {
        var buf = [UInt8](repeating: 0, count: 2048)
        while true {
            stateLock.lock()
            let running = udpRunning
            let kIn = activeKc2h
            let kOut = activeKh2c
            let expectedIp = pairedPeerIp
            stateLock.unlock()
            if !running { break }

            var srcAddr = sockaddr_storage()
            var srcLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let n = withUnsafeMutablePointer(to: &srcAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    recvfrom(fd, &buf, buf.count, 0, saPtr, &srcLen)
                }
            }
            if n < ProtocolConstants.headerSize + ProtocolConstants.aeadTagSize { continue }

            let pktData = Data(buf[0..<n])
            guard let hdr = try? PacketHeader.decode(from: pktData) else { continue }
            let (peerIp, peerPort) = Self.extractEndpoint(from: &srcAddr, len: srcLen)
            guard Self.isPrivateOrLoopbackSource(peerIp) else { continue }

            let isEnc = (hdr.flags & ProtocolConstants.flagEncrypted) != 0
            guard isEnc, let kIn, let expectedIp, peerIp == expectedIp else {
                onDecryptError?(peerIp)
                continue
            }
            let aad = pktData.prefix(ProtocolConstants.headerSize)
            let ct = pktData.dropFirst(ProtocolConstants.headerSize)
            guard let nonce = try? CryptoEngine.buildNonce(direction: .phoneToMac, sequence: hdr.sequence),
                  let payload = try? CryptoEngine.decrypt(key: kIn, nonce: nonce, ciphertextWithTag: Data(ct), aad: aad) else {
                onDecryptError?(peerIp)
                continue
            }

            let peerStorageData = withUnsafeBytes(of: srcAddr) { Data($0) }
            stateLock.lock()
            let accepted = activeKc2h != nil && replayWindow.checkAndAccept(hdr.sequence)
            if accepted {
                lastPeerAddrData = peerStorageData
            }
            stateLock.unlock()
            guard accepted else {
                onDecryptError?(peerIp)
                continue
            }

            if hdr.channel == .input {
                if hdr.msgType == InputMsg.gamepadState, let gp = try? GamepadState.decode(from: payload) {
                    onGamepadInput?(gp, hdr.sequence, peerIp, peerPort)
                } else if hdr.msgType == InputMsg.mouseEvent, payload.count >= 10 {
                    let action = payload[0]
                    let button = payload[1]
                    let dx = Int16(bitPattern: payload.readBigEndian(at: 2))
                    let dy = Int16(bitPattern: payload.readBigEndian(at: 4))
                    let sx = Int16(bitPattern: payload.readBigEndian(at: 6))
                    let sy = Int16(bitPattern: payload.readBigEndian(at: 8))
                    onMouseInput?(action, button, dx, dy, sx, sy, peerIp, peerPort)
                }
            } else if hdr.channel == .control && hdr.msgType == ControlMsg.disconnect {
                onPeerDisconnected?()
            } else if hdr.channel == .control && hdr.msgType == ControlMsg.clipboardSync && !payload.isEmpty {
                if payload.count <= Self.maxClipboardBytes, let text = String(data: payload, encoding: .utf8) {
                    onClipboardSync?(text)
                }
            } else if hdr.channel == .control && hdr.msgType == ControlMsg.versionInfo && !payload.isEmpty && payload.count <= 32 {
                if let peerVer = String(data: payload, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !peerVer.isEmpty {
                    onPeerVersion?(peerVer)
                }
                if let kOut, let replyPayload = localAppVersion.data(using: .utf8), !replyPayload.isEmpty {
                    let ts = (DispatchTime.now().uptimeNanoseconds - startTimeNs) / 1000
                    sendEncryptedUdpControl(msgType: ControlMsg.versionInfo, payload: replyPayload, ts: ts, to: &srcAddr, len: srcLen, fd: fd, key: kOut)
                }
            } else if hdr.channel == .control && hdr.msgType == ControlMsg.clockSyncPing && payload.count >= 8 {
                onClockPing?(peerIp, peerPort)
                guard let kOut else { continue }
                let t1: UInt64 = payload.readBigEndian(at: 0)
                let t2 = (DispatchTime.now().uptimeNanoseconds - startTimeNs) / 1000
                let t3 = (DispatchTime.now().uptimeNanoseconds - startTimeNs) / 1000
                let pong = ClockSyncPong(t1: t1, t2: t2, t3: t3).encode()
                sendEncryptedUdpControl(msgType: ControlMsg.clockSyncPong, payload: pong, ts: t3, to: &srcAddr, len: srcLen, fd: fd, key: kOut)
            }
        }
    }

    private func sendEncryptedUdpControl(
        msgType: UInt8,
        payload: Data,
        ts: UInt64,
        to srcAddr: inout sockaddr_storage,
        len srcLen: socklen_t,
        fd: Int32,
        key: SymmetricKey
    ) {
        stateLock.lock()
        h2cTxSeq &+= 1
        let seq = h2cTxSeq
        stateLock.unlock()
        let hdr = PacketHeader(
            channel: .control,
            msgType: msgType,
            flags: ProtocolConstants.flagEncrypted,
            sequence: seq,
            timestampUs: ts,
            payloadLen: UInt16(payload.count)
        ).encode()
        var wire = Data(capacity: ProtocolConstants.headerSize + payload.count + ProtocolConstants.aeadTagSize)
        wire.append(hdr)
        if let txNonce = try? CryptoEngine.buildNonce(direction: .macToPhone, sequence: seq),
           let sealed = try? CryptoEngine.encrypt(key: key, nonce: txNonce, plaintext: payload, aad: hdr) {
            wire.append(sealed)
            _ = wire.withUnsafeBytes { raw in
                withUnsafePointer(to: &srcAddr) { saPtr in
                    saPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                        sendto(fd, raw.baseAddress, wire.count, 0, sa, srcLen)
                    }
                }
            }
        }
    }

    private static func parseDeviceName(from req: Data, offset: Int) -> String? {
        guard req.count >= offset + 2 else { return nil }
        let nameLen = Int(req.readBigEndian(at: offset) as UInt16)
        guard nameLen > 0, req.count >= offset + 2 + nameLen else { return nil }
        let slice = req.subdata(in: (offset + 2)..<(offset + 2 + nameLen))
        guard let str = String(data: slice, encoding: .utf8) else { return nil }
        // Parity with the Rust host: strip control/ANSI/bidi-override
        // characters before the name reaches logs or the UI, cap at 48.
        let clean = String(str.unicodeScalars.filter { scalar in
            !CharacterSet.controlCharacters.contains(scalar)
                && !(0x202A...0x202E).contains(scalar.value)
                && !(0x2066...0x2069).contains(scalar.value)
                && scalar.value != 0x200E && scalar.value != 0x200F
                && scalar.value != 0xFEFF
        }).trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : String(clean.prefix(48))
    }

    private static func extractEndpoint(from storage: inout sockaddr_storage, len: socklen_t) -> (String, UInt16) {
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        var serv = [CChar](repeating: 0, count: Int(NI_MAXSERV))
        let res = withUnsafePointer(to: &storage) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                getnameinfo(sa, len, &host, socklen_t(host.count), &serv, socklen_t(serv.count), NI_NUMERICHOST | NI_NUMERICSERV)
            }
        }
        let ip = res == 0 ? String(cString: host) : "peer"
        let port = res == 0 ? (UInt16(String(cString: serv)) ?? 0) : 0
        return (ip, port)
    }

    public static func generateQRCode(from string: String) -> NSImage? {
        guard let data = string.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else {
            return nil
        }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("H", forKey: "inputCorrectionLevel")
        guard let output = filter.outputImage else { return nil }

        let ciContext = CIContext()
        let extent = output.extent.integral
        let w = Int(extent.width)
        guard w > 0, let cgMatrix = ciContext.createCGImage(output, from: extent) else { return nil }

        let bytesPerRow = w * 4
        var raw = [UInt8](repeating: 255, count: w * bytesPerRow)
        guard let sampleCtx = CGContext(
            data: &raw,
            width: w,
            height: w,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        sampleCtx.interpolationQuality = .none
        sampleCtx.draw(cgMatrix, in: CGRect(x: 0, y: 0, width: w, height: w))

        let quiet = 3
        let total = w + quiet * 2
        let scale: CGFloat = 10.0
        let pxW = Int(CGFloat(total) * scale)

        guard let ctx = CGContext(
            data: nil,
            width: pxW,
            height: pxW,
            bitsPerComponent: 8,
            bytesPerRow: pxW * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.translateBy(x: 0, y: CGFloat(pxW))
        ctx.scaleBy(x: 1, y: -1)

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: pxW, height: pxW))

        let center = CGFloat(pxW) * 0.5
        let rBall = CGFloat(w) * 0.115 * scale
        let rHalo = rBall + scale * 0.55

        let obsidian = CGColor(red: 20/255, green: 22/255, blue: 29/255, alpha: 1)
        let redTop = CGColor(red: 183/255, green: 28/255, blue: 28/255, alpha: 1)
        let redEye = CGColor(red: 211/255, green: 47/255, blue: 47/255, alpha: 1)
        let redBright = CGColor(red: 229/255, green: 57/255, blue: 53/255, alpha: 1)
        let pearlWhite = CGColor(red: 248/255, green: 250/255, blue: 252/255, alpha: 1)
        let accentGold = CGColor(red: 1, green: 202/255, blue: 40/255, alpha: 1)

        for my in 0..<w {
            for mx in 0..<w {
                let lum = raw[(my * w + mx) * 4]
                if lum >= 128 { continue }
                let cx = (CGFloat(mx + quiet) + 0.5) * scale
                let cy = (CGFloat(my + quiet) + 0.5) * scale
                if hypot(cx - center, cy - center) < rHalo + scale * 0.45 { continue }

                let isFinder = (mx < 7 && my < 7) || (mx >= w - 7 && my < 7) || (mx < 7 && my >= w - 7)
                if isFinder {
                    let isCore = ((2...4).contains(mx) && (2...4).contains(my))
                        || ((w - 5...w - 3).contains(mx) && (2...4).contains(my))
                        || ((2...4).contains(mx) && (w - 5...w - 3).contains(my))
                    ctx.setFillColor(isCore ? redEye : obsidian)
                    ctx.fill(CGRect(x: CGFloat(mx + quiet) * scale, y: CGFloat(my + quiet) * scale, width: scale, height: scale))
                } else {
                    ctx.setFillColor(my < w / 2 ? redTop : obsidian)
                    let r = scale * 0.43
                    ctx.fillEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
                }
            }
        }

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: center - rHalo, y: center - rHalo, width: rHalo * 2, height: rHalo * 2))

        ctx.setFillColor(obsidian)
        ctx.fillEllipse(in: CGRect(x: center - rBall, y: center - rBall, width: rBall * 2, height: rBall * 2))

        let rInner = rBall * 0.85
        ctx.saveGState()
        ctx.addEllipse(in: CGRect(x: center - rInner, y: center - rInner, width: rInner * 2, height: rInner * 2))
        ctx.clip()
        ctx.setFillColor(redBright)
        ctx.fill(CGRect(x: center - rInner, y: center - rInner, width: rInner * 2, height: rInner))
        ctx.setFillColor(pearlWhite)
        ctx.fill(CGRect(x: center - rInner, y: center, width: rInner * 2, height: rInner))
        ctx.setFillColor(obsidian)
        let beltH = rBall * 0.26
        ctx.fill(CGRect(x: center - rInner, y: center - beltH * 0.5, width: rInner * 2, height: beltH))
        ctx.restoreGState()

        let btnOuter = rBall * 0.34
        let btnMid = rBall * 0.22
        let btnCore = rBall * 0.12
        ctx.setFillColor(obsidian)
        ctx.fillEllipse(in: CGRect(x: center - btnOuter, y: center - btnOuter, width: btnOuter * 2, height: btnOuter * 2))
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: center - btnMid, y: center - btnMid, width: btnMid * 2, height: btnMid * 2))
        ctx.setFillColor(accentGold)
        ctx.fillEllipse(in: CGRect(x: center - btnCore, y: center - btnCore, width: btnCore * 2, height: btnCore * 2))

        guard let finalCG = ctx.makeImage() else { return nil }
        return NSImage(cgImage: finalCG, size: NSSize(width: pxW, height: pxW))
    }
}
