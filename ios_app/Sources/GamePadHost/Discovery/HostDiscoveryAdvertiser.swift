#if os(macOS)
import AppKit
import CoreImage
import CryptoKit
import Darwin
import Foundation
import Network

public final class HostDiscoveryAdvertiser: NSObject, ObservableObject {
    public static let bonjourServiceType = "_gamepad._tcp"
    private static let pairingTtlSeconds: TimeInterval = 300
    private static let maxPairAttempts = 5
    private static let pairWindowSeconds: TimeInterval = 120
    private static let pairLockoutSeconds: TimeInterval = 30
    // 4 player tunnels + pairing/reauth handshakes in flight.
    private static let maxConcurrentTcp = 8
    private static let maxClipboardBytes = 4096

    @Published public private(set) var isBonjourAdvertising = false
    @Published public private(set) var currentPin: String = ""
    @Published public private(set) var qrImage: NSImage?
    @Published public private(set) var qrPayload: String = ""
    @Published public private(set) var lanIp: String = "127.0.0.1"
    @Published public private(set) var listeningPort: UInt16 = 47890
    /// USB wired status line (§4c reliability rules), updated by every probe.
    @Published public private(set) var usbStatus: String = "USB: searching\u{2026}"
    @Published public private(set) var usbStatusIsReady = false

    public var trustedDeviceLookup: ((String) -> TrustedDevice?)?
    // Phase 4: every callback identifies the phone (deviceId, and the
    // player slot where input routing needs it) so HostController can
    // keep per-player state. onPaired also reports the assigned slot.
    public var onPaired: ((_ deviceId: String, _ deviceName: String, _ peerIp: String, _ rootPsk: Data?, _ slot: Int) -> Void)?
    public var onGamepadInput: ((GamepadState, UInt64, String, UInt16, String, Int) -> Void)?
    public var onMouseInput: ((UInt8, UInt8, Int16, Int16, Int16, Int16, String, UInt16, String) -> Void)?
    public var onClockPing: ((String, UInt16, String) -> Void)?
    public var onClipboardSync: ((String, String) -> Void)?
    public var onPeerDisconnected: ((String) -> Void)?
    public var onDecryptError: ((String) -> Void)?
    public var onPeerVersion: ((String, String) -> Void)?
    /// Verified peer lease claims, or nil when the peer's lease was cleared or rejected.
    public var onPeerEntitlement: ((String, LeaseClaims?) -> Void)?
    public var onUsbTunnelClosed: ((String) -> Void)?
    public var onNetworkHealthChanged: ((_ bonjourReady: Bool, _ udpBound: Bool, _ issue: String?) -> Void)?
    public var localAppVersion: String = "0.97.4"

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
        regeneratePairingCode(openPairing: true)
    }

    private var tcpListener: NWListener?
    private let netQueue = DispatchQueue(label: "com.gamepad.host.net", qos: .userInitiated)
    private let udpQueue = DispatchQueue(label: "com.gamepad.host.udp", qos: .userInteractive)
    private let stateLock = NSLock()
    private var hostId = Data(count: 16)
    private var activePin: String = ""
    private var activeQrSecret = Data(count: 16)
    private var pairingOpen: Bool = true
    private var pairingIssuedAt = Date()
    private var globalAttempts: [Date] = []
    private var globalLockedUntil: Date?
    private var reauthFailureAttempts: [Date] = []
    private var reauthLockedUntil: Date?
    private var concurrentTcpCount: Int = 0

    /// One phone's session: own keys, replay window, slot, transport.
    private struct Session {
        var deviceId: String
        var deviceName: String
        var peerIp: String
        var slot: Int
        var transport: SessionTransport = .udp
        var kc2h: SymmetricKey
        var kh2c: SymmetricKey
        var replayWindow = ReplayWindow()
        var h2cTxSeq: UInt64 = 0
        var lastPeerAddrData: Data?
        var isPro: Bool = false
        /// Expiry of the verified lease backing `isPro` (unix seconds).
        var proExpiresAtUnix: Int64 = 0
    }

    private var localProActive: Bool = false

    public func setLocalPro(_ active: Bool) {
        stateLock.lock()
        localProActive = active
        stateLock.unlock()
    }

    /// Effective simultaneous player limit under `stateLock` (Free: P1, Pro: P1-P4).
    /// A peer counts only while its verified lease is unexpired.
    private func activeMaxPlayersLocked() -> Int {
        let now = LicenseVerifier.effectiveNowUnix()
        let anyPro = localProActive || sessions.values.contains {
            $0.isPro && now < $0.proExpiresAtUnix
        }
        return PlayerSlots.maxPlayers(isPro: anyPro)
    }

    /// Handles an entitlement message (`leaseBody + "\n" + sigHex`, or
    /// empty to clear). The version-info tag is not consulted: peer
    /// status comes only from a verified, unexpired lease. An invalid
    /// or oversized payload clears any prior lease for the session.
    private func handleEntitlement(deviceId: String, payload: Data) {
        var verifiedClaims: LeaseClaims?
        let now = LicenseVerifier.effectiveNowUnix()
        if !payload.isEmpty,
           payload.count <= ProtocolConstants.maxEntitlementPayloadBytes,
           let text = String(data: payload, encoding: .utf8) {
            let parts = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            if parts.count == 2,
               let claims = LicenseVerifier.verifyLeaseBearer(
                   leaseBody: parts[0],
                   leaseSigHex: parts[1],
                   nowEpochSecs: now
               ) {
                verifiedClaims = claims
            }
        }
        stateLock.lock()
        var sessionExists = false
        if var sess = sessions[deviceId] {
            sessionExists = true
            sess.isPro = verifiedClaims != nil
            sess.proExpiresAtUnix = verifiedClaims?.leasedUntilUnix ?? 0
            sessions[deviceId] = sess
        }
        stateLock.unlock()
        onPeerEntitlement?(deviceId, sessionExists ? verifiedClaims : nil)
    }
    /// Live sessions keyed by deviceId (Phase 4 multi-controller).
    private var sessions: [String: Session] = [:]
    private var udpSocketFd: Int32 = -1
    private var udpRunning = false
    private var bonjourReadyState = false
    private var lastHostName: String = Host.current().localizedName ?? "Mac"
    private var usbAttempts: [String] = []
    private var lastUsbStatusMessage: String = ""
    private let startTimeNs = DispatchTime.now().uptimeNanoseconds

    public func setPairingOpen(_ open: Bool) {
        stateLock.lock()
        pairingOpen = open
        stateLock.unlock()
    }

    public func start(port: UInt16 = 47890, hostName: String = Host.current().localizedName ?? "Mac") {
        stop()
        lastHostName = hostName
        regeneratePairingCode(hostName: hostName, openPairing: true)
        startBonjour(port: port, hostName: hostName)
        startUdpServer(port: port)
    }

    public func stop() {
        usbTimer?.cancel()
        usbTimer = nil
        tcpListener?.cancel()
        tcpListener = nil
        DispatchQueue.main.async {
            self.isBonjourAdvertising = false
        }
        stopUdpServer()
        clearSessionKey()
    }

    /// Drop every session (host stop / emergency disconnect).
    public func clearSessionKey() {
        stateLock.lock()
        sessions = [:]
        stateLock.unlock()
    }

    /// Drop one session, freeing its slot; others are untouched.
    public func clearSession(deviceId: String) {
        stateLock.lock()
        sessions.removeValue(forKey: deviceId)
        stateLock.unlock()
    }

    public func activeSessionMatches(deviceId: String) -> Bool {
        stateLock.lock()
        let matches = sessions[deviceId] != nil
        stateLock.unlock()
        return matches
    }

    public var connectedSessionCount: Int {
        stateLock.lock()
        defer { stateLock.unlock() }
        return sessions.count
    }

    /// Tell every connected phone the host is going away.
    public func sendDisconnectNotice() {
        stateLock.lock()
        let ids = Array(sessions.keys)
        stateLock.unlock()
        for id in ids {
            sendDisconnectNotice(deviceId: id)
        }
    }

    /// Tell one phone it was kicked / revoked.
    public func sendDisconnectNotice(deviceId: String) {
        stateLock.lock()
        let fd = udpSocketFd
        var target: (key: SymmetricKey, seq: UInt64, peerData: Data)?
        if var sess = sessions[deviceId], let peerData = sess.lastPeerAddrData {
            sess.h2cTxSeq &+= 1
            sessions[deviceId] = sess
            target = (sess.kh2c, sess.h2cTxSeq, peerData)
        }
        stateLock.unlock()

        guard let target, fd >= 0,
              target.peerData.count == MemoryLayout<sockaddr_storage>.size else { return }
        let ts = (DispatchTime.now().uptimeNanoseconds - startTimeNs) / 1000
        let hdr = PacketHeader(
            channel: .control,
            msgType: ControlMsg.disconnect,
            flags: ProtocolConstants.flagEncrypted,
            sequence: target.seq,
            timestampUs: ts,
            payloadLen: 0
        ).encode()
        var wire = Data(capacity: 48)
        wire.append(hdr)
        guard let nonce = try? CryptoEngine.buildNonce(direction: .macToPhone, sequence: target.seq),
              let sealed = try? CryptoEngine.encrypt(key: target.key, nonce: nonce, plaintext: Data(), aad: hdr) else {
            return
        }
        wire.append(sealed)
        let peerData = target.peerData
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

    /// Identify the sending phone by trial decryption against the
    /// session map (peer-IP match first; at most maxPlayers attempts).
    /// AEAD key possession is the identity, so a phone whose IP changed
    /// (Wi-Fi <-> tethering) keeps its slot. On success the session's
    /// replay window is checked and transport/peer updated atomically.
    /// Returns (deviceId, slot, kh2c, payload) or nil.
    private func authenticatePacket(
        _ pktData: Data,
        hdr: PacketHeader,
        peerIp: String,
        transport: SessionTransport,
        peerAddrData: Data? = nil
    ) -> (deviceId: String, slot: Int, kh2c: SymmetricKey, payload: Data)? {
        stateLock.lock()
        let singleCandidate: Session?
        let candidates: [Session]
        if sessions.count == 1, let only = sessions.values.first {
            singleCandidate = only
            candidates = []
        } else if sessions.isEmpty {
            stateLock.unlock()
            return nil
        } else {
            singleCandidate = nil
            candidates = sessions.values.sorted { a, b in
                let aMatch = a.peerIp == peerIp
                let bMatch = b.peerIp == peerIp
                if aMatch != bMatch { return aMatch }
                return a.slot < b.slot
            }
        }
        stateLock.unlock()
        let aad = pktData.prefix(ProtocolConstants.headerSize)
        let ct = Data(pktData.dropFirst(ProtocolConstants.headerSize))
        guard let nonce = try? CryptoEngine.buildNonce(direction: .phoneToMac, sequence: hdr.sequence) else {
            return nil
        }
        let orderedCandidates = singleCandidate.map { [$0] } ?? candidates
        for candidate in orderedCandidates {
            guard let payload = try? CryptoEngine.decrypt(
                key: candidate.kc2h, nonce: nonce, ciphertextWithTag: ct, aad: aad
            ) else { continue }
            stateLock.lock()
            guard var sess = sessions[candidate.deviceId] else {
                stateLock.unlock()
                return nil
            }
            let accepted = sess.replayWindow.checkAndAccept(hdr.sequence)
            if accepted {
                sess.transport = transport
                sess.peerIp = peerIp
                if let peerAddrData {
                    sess.lastPeerAddrData = peerAddrData
                }
                sessions[candidate.deviceId] = sess
            }
            stateLock.unlock()
            guard accepted else { return nil }
            return (candidate.deviceId, sess.slot, sess.kh2c, payload)
        }
        return nil
    }

    /// Next host->phone sequence for a session (nil if it vanished).
    private func nextTxSeq(deviceId: String) -> UInt64? {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard var sess = sessions[deviceId] else { return nil }
        sess.h2cTxSeq &+= 1
        sessions[deviceId] = sess
        return sess.h2cTxSeq
    }

    public func regeneratePairingCode(
        hostName: String = Host.current().localizedName ?? "Mac",
        openPairing: Bool = true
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
        stateLock.unlock()
        DispatchQueue.main.async {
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
        let ignoredPrefixes = ["lo", "utun", "awdl", "llw", "bridge", "anpi", "ap", "gif", "stf"]
        var enFallback: String?
        var anyFallback: String?
        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let iface = ptr.pointee
            let flags = Int32(iface.ifa_flags)
            guard (flags & IFF_UP) != 0,
                  (flags & IFF_RUNNING) != 0,
                  (flags & IFF_LOOPBACK) == 0,
                  let sa = iface.ifa_addr,
                  sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: iface.ifa_name)
            if ignoredPrefixes.contains(where: { name.hasPrefix($0) }) { continue }
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 else {
                continue
            }
            let ip = String(cString: hostname)
            if ip.hasPrefix("169.254.") { continue }
            if name == "en0" { return ip }
            if name.hasPrefix("en"), enFallback == nil {
                enFallback = ip
            } else if anyFallback == nil {
                anyFallback = ip
            }
        }
        return enFallback ?? anyFallback
    }

    private func startBonjour(port: UInt16, hostName: String) {
        do {
            let nwPort = NWEndpoint.Port(rawValue: port) ?? .any
            let tcpOptions = NWProtocolTCP.Options()
            tcpOptions.noDelay = true
            let tcpParams = NWParameters(tls: nil, tcp: tcpOptions)
            tcpParams.allowLocalEndpointReuse = true
            tcpParams.includePeerToPeer = true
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
                return Self.normalizeIp("\(host)")
            }
            return "peer"
        }()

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
        var pinnedDeviceId: String?
        let closeTunnel = { [weak self] in
            if let devId = pinnedDeviceId {
                self?.onUsbTunnelClosed?(devId)
            }
            finish()
        }
        if !processEncryptedTcpFrame(firstFrame, conn: conn, peerIp: peerIp, pinnedDeviceId: &pinnedDeviceId) {
            closeTunnel()
            return
        }
        func readNext() {
            readTcpFrame(conn) { [weak self] frame in
                guard let self, let frame else {
                    closeTunnel()
                    return
                }
                if self.processEncryptedTcpFrame(frame, conn: conn, peerIp: peerIp, pinnedDeviceId: &pinnedDeviceId) {
                    readNext()
                } else {
                    closeTunnel()
                }
            }
        }
        readNext()
    }

    private func processEncryptedTcpFrame(
        _ pktData: Data,
        conn: NWConnection,
        peerIp: String,
        pinnedDeviceId: inout String?
    ) -> Bool {
        guard pktData.count >= ProtocolConstants.headerSize + ProtocolConstants.aeadTagSize,
              let hdr = try? PacketHeader.decode(from: pktData) else {
            return false
        }
        if let pinned = pinnedDeviceId, !activeSessionMatches(deviceId: pinned) {
            return false
        }
        let isEnc = (hdr.flags & ProtocolConstants.flagEncrypted) != 0
        guard isEnc,
              let auth = authenticatePacket(pktData, hdr: hdr, peerIp: peerIp, transport: .tcpUsb) else {
            onDecryptError?(peerIp)
            if let pinned = pinnedDeviceId {
                return activeSessionMatches(deviceId: pinned)
            }
            return false
        }
        if let pinned = pinnedDeviceId {
            guard auth.deviceId == pinned else { return false }
        } else {
            pinnedDeviceId = auth.deviceId
        }
        let (deviceId, slot, kOut, payload) = (auth.deviceId, auth.slot, auth.kh2c, auth.payload)

        if hdr.channel == .input {
            if hdr.msgType == InputMsg.gamepadState, let gp = try? GamepadState.decode(from: payload) {
                onGamepadInput?(gp, hdr.sequence, peerIp, 0, deviceId, slot)
            } else if hdr.msgType == InputMsg.mouseEvent, payload.count >= 10 {
                let action = payload[0]
                let button = payload[1]
                let dx = Int16(bitPattern: payload.readBigEndian(at: 2))
                let dy = Int16(bitPattern: payload.readBigEndian(at: 4))
                let sx = Int16(bitPattern: payload.readBigEndian(at: 6))
                let sy = Int16(bitPattern: payload.readBigEndian(at: 8))
                onMouseInput?(action, button, dx, dy, sx, sy, peerIp, 0, deviceId)
            }
        } else if hdr.channel == .control && hdr.msgType == ControlMsg.disconnect {
            onPeerDisconnected?(deviceId)
            return false
        } else if hdr.channel == .control && hdr.msgType == ControlMsg.clipboardSync && !payload.isEmpty {
            if payload.count <= Self.maxClipboardBytes, let text = String(data: payload, encoding: .utf8) {
                onClipboardSync?(text, deviceId)
            }
        } else if hdr.channel == .control && hdr.msgType == ControlMsg.versionInfo && !payload.isEmpty && payload.count <= 32 {
            if let peerVer = String(data: payload, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !peerVer.isEmpty {
                onPeerVersion?(peerVer, deviceId)
            }
            if let replyPayload = localAppVersion.data(using: .utf8), !replyPayload.isEmpty {
                let ts = (DispatchTime.now().uptimeNanoseconds - startTimeNs) / 1000
                sendEncryptedTcpControl(conn: conn, msgType: ControlMsg.versionInfo, payload: replyPayload, ts: ts, key: kOut, deviceId: deviceId)
            }
        } else if hdr.channel == .control && hdr.msgType == ControlMsg.entitlement {
            handleEntitlement(deviceId: deviceId, payload: payload)
        } else if hdr.channel == .control && hdr.msgType == ControlMsg.clockSyncPing && payload.count >= 8 {
            onClockPing?(peerIp, 0, deviceId)
            let t1: UInt64 = payload.readBigEndian(at: 0)
            let t2 = (DispatchTime.now().uptimeNanoseconds - startTimeNs) / 1000
            let t3 = (DispatchTime.now().uptimeNanoseconds - startTimeNs) / 1000
            let pong = ClockSyncPong(t1: t1, t2: t2, t3: t3).encode()
            sendEncryptedTcpControl(conn: conn, msgType: ControlMsg.clockSyncPong, payload: pong, ts: t3, key: kOut, deviceId: deviceId)
        }
        return true
    }

    private func sendEncryptedTcpControl(
        conn: NWConnection,
        msgType: UInt8,
        payload: Data,
        ts: UInt64,
        key: SymmetricKey,
        deviceId: String
    ) {
        guard let seq = nextTxSeq(deviceId: deviceId) else { return }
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
            let hasSession = !self.sessions.isEmpty
            // Prefer a loopback (ADB tunnel) peer for the status line.
            let sessionValues = Array(self.sessions.values)
            let loopbackIp = sessionValues.first {
                $0.peerIp == "127.0.0.1" || $0.peerIp == "::1" || $0.peerIp == "::ffff:127.0.0.1"
            }?.peerIp
            let peerIp: String? = loopbackIp ?? sessionValues.min(by: { $0.slot < $1.slot })?.peerIp
            self.stateLock.unlock()
            if hasSession {
                if peerIp == "127.0.0.1" || peerIp == "::1" || peerIp == "::ffff:127.0.0.1" {
                    self.setUsbStatus("USB: connected (ADB tunnel)", ready: true)
                } else if let peerIp, peerIp.hasPrefix("192.168.42.") {
                    self.setUsbStatus("USB: connected (tethering)", ready: true)
                } else {
                    self.setUsbStatus("USB: not in use (Wi-Fi connected)", ready: false)
                }
            } else {
                self.setupAdbUsbBridge(silent: true)
            }
        }
        t.resume()
        usbTimer = t
    }

    // MARK: - USB wired mode (§4b fixes + §4c step 4)
    //
    // macOS limitation: Android USB tethering (RNDIS/NCM) has no built-in
    // driver on macOS for most phones, so the ADB tunnel remains the main
    // wired path here. If a tethering interface does appear (driver
    // installed, or a phone macOS supports), it is detected by its
    // 192.168.42.x address and reported ready; the phone then connects
    // over it with the normal protocol, no adb needed.

    /// Private adb server port so our adb never collides with Android
    /// Studio's server on the default 5037.
    private static let adbServerPort = "5038"

    public enum AdbDeviceState: Equatable {
        case noDevice
        case unauthorized
        case offline
        case ready(String)
        case other(String)
    }

    /// Parse `adb devices` output; most actionable state wins, physical
    /// device before emulator, unauthorized before a ready emulator.
    public static func parseAdbDevices(_ output: String) -> AdbDeviceState {
        var readyPhysical: String?
        var readyEmulator: String?
        var sawUnauthorized = false
        var sawOffline = false
        var other: String?
        for rawLine in output.split(separator: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("*") || line.hasPrefix("List of devices") {
                continue
            }
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 2 else { continue }
            let serial = String(parts[0])
            switch String(parts[1]) {
            case "device":
                if serial.hasPrefix("emulator-") {
                    if readyEmulator == nil { readyEmulator = serial }
                } else if readyPhysical == nil {
                    readyPhysical = serial
                }
            case "unauthorized":
                sawUnauthorized = true
            case "offline":
                sawOffline = true
            default:
                if other == nil { other = String(parts[1]) }
            }
        }
        if let readyPhysical { return .ready(readyPhysical) }
        if sawUnauthorized { return .unauthorized }
        if let readyEmulator { return .ready(readyEmulator) }
        if sawOffline { return .offline }
        if let other { return .other(other) }
        return .noDevice
    }

    /// Ordered adb candidates: bundled platform-tools first, then PATH,
    /// then Homebrew / SDK locations. Deduplicated, order preserved.
    private static func adbCandidates() -> [String] {
        var out: [String] = []
        func push(_ path: String) {
            if !out.contains(path) { out.append(path) }
        }
        if let resources = Bundle.main.resourceURL {
            push(resources.appendingPathComponent("platform-tools/adb").path)
        }
        if let exeDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            push(exeDir.appendingPathComponent("platform-tools/adb").path)
            push(exeDir.appendingPathComponent("adb").path)
        }
        let pathEnv = ProcessInfo.processInfo.environment["PATH"] ?? ""
        for dir in pathEnv.split(separator: ":") where !dir.isEmpty {
            push("\(dir)/adb")
        }
        push("/opt/homebrew/bin/adb")
        push("/usr/local/bin/adb")
        push(FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Android/sdk/platform-tools/adb").path)
        return out
    }

    private static func runAdb(_ path: String, _ args: [String]) -> (status: Int32, stdout: String, stderr: String)? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = ["-P", adbServerPort] + args
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe
        let exitSem = DispatchSemaphore(value: 0)
        proc.terminationHandler = { _ in exitSem.signal() }
        do {
            try proc.run()
        } catch {
            return nil
        }
        let ioGroup = DispatchGroup()
        var outData = Data()
        var errData = Data()
        ioGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            ioGroup.leave()
        }
        ioGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            ioGroup.leave()
        }
        if exitSem.wait(timeout: .now() + 5.0) == .timedOut {
            proc.terminate()
            _ = exitSem.wait(timeout: .now() + 1.0)
            return nil
        }
        _ = ioGroup.wait(timeout: .now() + 1.0)
        let stdout = String(data: outData, encoding: .utf8) ?? ""
        let stderr = String(data: errData, encoding: .utf8) ?? ""
        return (proc.terminationStatus, stdout, stderr)
    }

    /// All IPv4 interfaces as (name, address), for tether detection and
    /// the diagnostics export.
    public static func ipv4Interfaces() -> [(name: String, ip: String)] {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }
        var out: [(name: String, ip: String)] = []
        for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
            let iface = ptr.pointee
            guard let sa = iface.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: iface.ifa_name)
            if name == "lo0" { continue }
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(sa, socklen_t(sa.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
            out.append((name: name, ip: String(cString: hostname)))
        }
        return out
    }

    /// Tethering interface, if one exists. macOS interface names (en5, …)
    /// carry no RNDIS hint, so this keys on the 192.168.42.x subnet Android
    /// USB tethering hands out; the address is read, never assumed.
    public static func tetherInterface() -> (name: String, ip: String)? {
        ipv4Interfaces().first { $0.ip.hasPrefix("192.168.42.") }
    }

    private func setUsbStatus(_ message: String, ready: Bool) {
        stateLock.lock()
        let changed = lastUsbStatusMessage != message
        lastUsbStatusMessage = message
        stateLock.unlock()
        if changed {
            HostLogger.shared.log(message, level: ready ? .info : .warn)
        }
        DispatchQueue.main.async {
            self.usbStatus = message
            self.usbStatusIsReady = ready
        }
    }

    public func diagnosticsText() -> String {
        stateLock.lock()
        let attempts = usbAttempts
        stateLock.unlock()
        var lines: [String] = []
        lines.append("GamePad Host diagnostics (macOS)")
        lines.append("version: \(localAppVersion)")
        lines.append("listening port: \(listeningPort) lan: \(lanIp)")
        stateLock.lock()
        let sessionLines = sessions.values
            .sorted { $0.slot < $1.slot }
            .map { "  player \($0.slot) \($0.deviceName) (\($0.peerIp)) via \($0.transport.rawValue)" }
        stateLock.unlock()
        lines.append("sessions: \(sessionLines.count) connected")
        lines.append(contentsOf: sessionLines)
        lines.append("usb: \(usbStatus)")
        if let tether = Self.tetherInterface() {
            lines.append("tether adapter: \(tether.name) (\(tether.ip))")
        } else {
            lines.append("tether adapter: none detected (macOS usually needs a driver; ADB is the main wired path)")
        }
        lines.append("interfaces:")
        for iface in Self.ipv4Interfaces() {
            lines.append("  \(iface.name): \(iface.ip)")
        }
        lines.append("adb probe attempts:")
        if attempts.isEmpty {
            lines.append("  (no probe yet)")
        }
        for line in attempts {
            lines.append("  \(line)")
        }
        return lines.joined(separator: "\n")
    }

    /// Try every adb candidate (§4b: never return on the first failure),
    /// `adb devices` first for a state-specific message, reverse on the
    /// real listening port. Status is published to the UI either way.
    public func setupAdbUsbBridge(silent: Bool = false, completion: ((Result<String, Error>) -> Void)? = nil) {
        let port = listeningPort == 0 ? UInt16(47890) : listeningPort
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let tether = Self.tetherInterface()
            let spec = "tcp:\(port)"
            var attempts: [String] = []
            var bestFailure: (rank: Int, message: String)?

            func noteFailure(rank: Int, message: String) {
                if bestFailure == nil || rank > (bestFailure?.rank ?? 0) {
                    bestFailure = (rank: rank, message: message)
                }
            }
            func finish(_ result: Result<String, Error>, status: String, ready: Bool) {
                self.stateLock.lock()
                self.usbAttempts = attempts
                self.stateLock.unlock()
                self.setUsbStatus(status, ready: ready)
                _ = silent // status line + log-on-change cover both modes
                completion?(result)
            }

            for path in Self.adbCandidates() where FileManager.default.isExecutableFile(atPath: path) {
                guard let devices = Self.runAdb(path, ["devices"]) else {
                    attempts.append("\(path): cannot run")
                    noteFailure(rank: 1, message: "USB: adb not found \u{2014} install Android Platform Tools (brew install android-platform-tools), or use USB tethering if a driver is installed")
                    continue
                }
                if devices.status != 0 {
                    let err = devices.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                    attempts.append("\(path): adb devices failed: \(err)")
                    noteFailure(rank: 3, message: "USB: adb devices failed: \(err)")
                    continue
                }
                let state = Self.parseAdbDevices(devices.stdout)
                attempts.append("\(path): adb devices \u{2192} \(state)")
                switch state {
                case .ready(let serial):
                    let rev = Self.runAdb(path, ["-s", serial, "reverse", spec, spec])
                    if let rev, rev.status == 0 {
                        attempts.append("\(path): adb -P \(Self.adbServerPort) -s \(serial) reverse \(spec) \(spec) \u{2192} ok")
                        let msg = "USB: tunnel ready (127.0.0.1:\(port)) \u{2014} tap Connect via USB on the phone"
                        finish(.success(msg), status: msg, ready: true)
                        return
                    }
                    let err = rev?.stderr.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    attempts.append("\(path): adb reverse failed: \(err)")
                    noteFailure(rank: 3, message: "USB: adb reverse failed: \(err)")
                case .unauthorized:
                    noteFailure(rank: 5, message: "USB: waiting for authorization \u{2014} accept the USB debugging prompt on the phone")
                case .offline:
                    noteFailure(rank: 4, message: "USB: device offline \u{2014} set USB mode to File Transfer (not charging only), then replug")
                case .noDevice:
                    noteFailure(rank: 2, message: "USB: no cable / tethering off \u{2014} enable USB debugging for the ADB tunnel (macOS tethering usually needs a driver)")
                case .other(let stateName):
                    noteFailure(rank: 3, message: "USB: device in unexpected state '\(stateName)' \u{2014} replug the cable")
                }
                // A working adb binary already queried the private ADB server; don't re-probe duplicates on PATH.
                if case .ready = state {} else { break }
            }

            if attempts.isEmpty {
                noteFailure(rank: 1, message: "USB: adb not found \u{2014} install Android Platform Tools (brew install android-platform-tools), or use USB tethering if a driver is installed")
            }
            // A live tethering interface beats any adb failure: the phone
            // can connect over the cable network with no tunnel at all.
            if let tether {
                let msg = "USB: tethering ready (\(tether.name) \(tether.ip)) \u{2014} tap Connect via USB on the phone"
                finish(.success(msg), status: msg, ready: true)
                return
            }
            let message = bestFailure?.message
                ?? "USB: no cable / tethering off \u{2014} enable USB debugging for the ADB tunnel"
            let err = NSError(domain: "USB", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
            finish(.failure(err), status: message, ready: false)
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
        var frame = Data(capacity: 4 + hdr.count + payload.count)
        frame.appendBigEndian(UInt32(hdr.count + payload.count))
        frame.append(hdr)
        frame.append(payload)
        // Send with .finalMessage so macOS flushes pairResult + TCP FIN instead of racing a TCP RST on cancel().
        conn.send(content: frame, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
            guard let self else {
                completion()
                return
            }
            self.netQueue.asyncAfter(deadline: .now() + 0.2) {
                completion()
            }
        })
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
        let maxAllowed = activeMaxPlayersLocked()
        if sessions.count >= maxAllowed {
            stateLock.unlock()
            sendPairResult(conn, status: PlayerSlots.pairStatusHostFull, completion: finish)
            let msg = maxAllowed == PlayerSlots.freeMaxPlayers
                ? "Rejected pairing from \(peerIp) (P2–P4 multiplayer requires GamePad Pro)"
                : "Rejected pairing from \(peerIp) (host full: \(maxAllowed) players)"
            HostLogger.shared.log(msg, level: .warn)
            return
        }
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
            regeneratePairingCode(hostName: lastHostName, openPairing: true)
            sendPairResult(conn, status: 1, completion: finish)
            HostLogger.shared.log("Pairing code expired — rotated PIN/QR", level: .warn)
            return
        }

        let now = Date()
        if let until = globalLockedUntil {
            if now < until {
                stateLock.unlock()
                sendPairResult(conn, status: 1, completion: finish)
                HostLogger.shared.log("Pairing globally rate-limited", level: .warn)
                return
            }
            globalLockedUntil = nil
            globalAttempts.removeAll()
        }
        globalAttempts.removeAll { now.timeIntervalSince($0) >= Self.pairWindowSeconds }
        globalAttempts.append(now)
        if globalAttempts.count > Self.maxPairAttempts {
            globalLockedUntil = now.addingTimeInterval(Self.pairLockoutSeconds)
            globalAttempts.removeAll()
            stateLock.unlock()
            regeneratePairingCode(hostName: lastHostName, openPairing: true)
            sendPairResult(conn, status: 1, completion: finish)
            HostLogger.shared.log("Global pairing limit reached — rotated PIN/QR", level: .warn)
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
                    let shouldRotate = self.globalAttempts.count >= Self.maxPairAttempts
                    if shouldRotate {
                        self.globalLockedUntil = Date().addingTimeInterval(Self.pairLockoutSeconds)
                        self.globalAttempts.removeAll()
                    }
                    self.stateLock.unlock()
                    if shouldRotate {
                        self.regeneratePairingCode(hostName: self.lastHostName, openPairing: true)
                        HostLogger.shared.log("Too many wrong pairing attempts — rotated PIN/QR", level: .warn)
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
                // Capacity re-check under the same lock as activation:
                // concurrent pairings must not both take the last slot.
                let maxAllowedCommit = self.activeMaxPlayersLocked()
                let existingSession = self.sessions[devIdHex]
                let existingPro = (existingSession?.isPro ?? false)
                    && LicenseVerifier.effectiveNowUnix() < (existingSession?.proExpiresAtUnix ?? 0)
                let existingProExpiry = existingPro ? (existingSession?.proExpiresAtUnix ?? 0) : 0
                guard let slot = PlayerSlots.slotForConnect(
                    existingSlot: self.sessions[devIdHex]?.slot,
                    occupied: self.sessions.values.map(\.slot),
                    maxPlayers: maxAllowedCommit
                ) else {
                    self.stateLock.unlock()
                    self.sendPairResult(conn, status: PlayerSlots.pairStatusHostFull, completion: finish)
                    let msg = maxAllowedCommit == PlayerSlots.freeMaxPlayers
                        ? "Rejected pairing from \(peerIp) (P2–P4 multiplayer requires GamePad Pro)"
                        : "Rejected pairing from \(peerIp) (host full)"
                    HostLogger.shared.log(msg, level: .warn)
                    return
                }
                self.globalAttempts.removeAll()
                self.globalLockedUntil = nil
                self.sessions[devIdHex] = Session(
                    deviceId: devIdHex,
                    deviceName: resolvedName,
                    peerIp: peerIp,
                    slot: slot,
                    kc2h: kC2H,
                    kh2c: kH2C,
                    isPro: existingPro,
                    proExpiresAtUnix: existingProExpiry
                )
                self.stateLock.unlock()

                // Close pairing until reopened for the next player;
                // existing sessions are untouched.
                self.regeneratePairingCode(hostName: self.lastHostName, openPairing: false)
                let rootData = rootPsk.withUnsafeBytes { Data($0) }
                self.onPaired?(devIdHex, resolvedName, peerIp, rootData, slot)

                var extra = Data(capacity: 16 + spakeOut.hostMac.count)
                extra.append(hId)
                extra.append(spakeOut.hostMac)
                self.sendPairResult(conn, status: 0, extra: extra, completion: finish)
            }
        }
    }

    private func recordReauthFailureLocked(now: Date = Date()) {
        reauthFailureAttempts.removeAll { now.timeIntervalSince($0) >= Self.pairWindowSeconds }
        reauthFailureAttempts.append(now)
        if reauthFailureAttempts.count > Self.maxPairAttempts {
            reauthLockedUntil = now.addingTimeInterval(Self.pairLockoutSeconds)
            reauthFailureAttempts.removeAll()
        }
    }

    private func handleSessionHello(_ conn: NWConnection, req: Data, peerIp: String, finish: @escaping () -> Void) {
        let now = Date()
        stateLock.lock()
        if let until = reauthLockedUntil {
            if until > now {
                stateLock.unlock()
                HostLogger.shared.log("Re-auth rate-limited for \(peerIp)", level: .warn)
                sendPairResult(conn, status: 4, completion: finish)
                return
            }
            reauthLockedUntil = nil
            reauthFailureAttempts.removeAll()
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
            recordReauthFailureLocked()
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
                    self.recordReauthFailureLocked()
                    self.stateLock.unlock()
                    self.sendPairResult(conn, status: 2, completion: finish)
                    return
                }

                let (kC2H, kH2C) = CryptoEngine.deriveDirectionalKeys(
                    rootPsk: rootPsk,
                    clientNonce: clientNonce,
                    hostNonce: hostNonce
                )
                let resolvedName = deviceName ?? trusted.name
                self.stateLock.lock()
                self.reauthFailureAttempts.removeAll()
                self.reauthLockedUntil = nil
                // Full host: only a device already holding a slot may
                // re-authenticate (replaces its own session).
                let maxAllowedReconnect = self.activeMaxPlayersLocked()
                let existingSession = self.sessions[devIdHex]
                let existingPro = (existingSession?.isPro ?? false)
                    && LicenseVerifier.effectiveNowUnix() < (existingSession?.proExpiresAtUnix ?? 0)
                let existingProExpiry = existingPro ? (existingSession?.proExpiresAtUnix ?? 0) : 0
                guard let slot = PlayerSlots.slotForConnect(
                    existingSlot: self.sessions[devIdHex]?.slot,
                    occupied: self.sessions.values.map(\.slot),
                    maxPlayers: maxAllowedReconnect
                ) else {
                    self.stateLock.unlock()
                    self.sendPairResult(conn, status: PlayerSlots.pairStatusHostFull, completion: finish)
                    let msg = maxAllowedReconnect == PlayerSlots.freeMaxPlayers
                        ? "Rejected reconnect from \(peerIp) (P2–P4 multiplayer requires GamePad Pro)"
                        : "Rejected reconnect from \(peerIp) (host full)"
                    HostLogger.shared.log(msg, level: .warn)
                    return
                }
                self.sessions[devIdHex] = Session(
                    deviceId: devIdHex,
                    deviceName: resolvedName,
                    peerIp: peerIp,
                    slot: slot,
                    kc2h: kC2H,
                    kh2c: kH2C,
                    isPro: existingPro,
                    proExpiresAtUnix: existingProExpiry
                )
                let hId = self.hostId
                self.stateLock.unlock()

                self.onPaired?(devIdHex, resolvedName, peerIp, nil, slot)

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

    private func readExact(_ conn: NWConnection, count: Int, completion: @escaping (Data?) -> Void) {
        var buffer = Data()
        buffer.reserveCapacity(count)
        func nextChunk() {
            let remaining = count - buffer.count
            guard remaining > 0 else {
                completion(buffer)
                return
            }
            conn.receive(minimumIncompleteLength: 1, maximumLength: remaining) { data, _, isComplete, err in
                if let data, !data.isEmpty {
                    buffer.append(data)
                    if buffer.count == count {
                        completion(buffer)
                        return
                    }
                }
                if err != nil || isComplete {
                    completion(nil)
                    return
                }
                nextChunk()
            }
        }
        nextChunk()
    }

    private func readTcpFrame(_ conn: NWConnection, completion: @escaping (Data?) -> Void) {
        readExact(conn, count: 4) { [weak self] lenData in
            guard let self, let lenData, lenData.count == 4 else {
                completion(nil)
                return
            }
            let frameLen = Int(lenData.readBigEndian(at: 0) as UInt32)
            guard (ProtocolConstants.headerSize...65536).contains(frameLen) else {
                completion(nil)
                return
            }
            self.readExact(conn, count: frameLen) { body in
                guard let body, body.count == frameLen else {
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
        var fd = socket(AF_INET6, SOCK_DGRAM, 0)
        var isDualStack = false
        if fd >= 0 {
            var no: Int32 = 0
            if setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &no, socklen_t(MemoryLayout<Int32>.size)) == 0 {
                isDualStack = true
            } else {
                close(fd)
                fd = -1
            }
        }
        if fd < 0 {
            fd = socket(AF_INET, SOCK_DGRAM, 0)
        }
        guard fd >= 0 else {
            HostLogger.shared.log("UDP socket creation failed", level: .error)
            onNetworkHealthChanged?(isBonjourReadyNow(), false, "UDP socket creation failed (errno \(errno))")
            return
        }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &yes, socklen_t(MemoryLayout<Int32>.size))
        var bufSize: Int32 = 262_144
        setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &bufSize, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &bufSize, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 2, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        let bindRes: Int32
        if isDualStack {
            var addr6 = sockaddr_in6()
            addr6.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            addr6.sin6_family = sa_family_t(AF_INET6)
            addr6.sin6_port = port.bigEndian
            addr6.sin6_addr = in6addr_any
            bindRes = withUnsafePointer(to: &addr6) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in6>.size))
                }
            }
        } else {
            var addr = sockaddr_in()
            addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            addr.sin_family = sa_family_t(AF_INET)
            addr.sin_port = port.bigEndian
            addr.sin_addr = in_addr(s_addr: INADDR_ANY)
            bindRes = withUnsafePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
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
            _ = shutdown(fd, SHUT_RDWR)
            close(fd)
        }
    }

    private func udpReceiveLoop(fd: Int32) {
        var buf = [UInt8](repeating: 0, count: 2048)
        while true {
            stateLock.lock()
            let running = udpRunning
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

            let isEnc = (hdr.flags & ProtocolConstants.flagEncrypted) != 0
            let peerStorageData = withUnsafeBytes(of: srcAddr) { Data($0) }
            guard isEnc,
                  let auth = authenticatePacket(
                    pktData, hdr: hdr, peerIp: peerIp, transport: .udp,
                    peerAddrData: peerStorageData
                  ) else {
                onDecryptError?(peerIp)
                continue
            }
            let (deviceId, slot, kOut, payload) = (auth.deviceId, auth.slot, auth.kh2c, auth.payload)

            if hdr.channel == .input {
                if hdr.msgType == InputMsg.gamepadState, let gp = try? GamepadState.decode(from: payload) {
                    onGamepadInput?(gp, hdr.sequence, peerIp, peerPort, deviceId, slot)
                } else if hdr.msgType == InputMsg.mouseEvent, payload.count >= 10 {
                    let action = payload[0]
                    let button = payload[1]
                    let dx = Int16(bitPattern: payload.readBigEndian(at: 2))
                    let dy = Int16(bitPattern: payload.readBigEndian(at: 4))
                    let sx = Int16(bitPattern: payload.readBigEndian(at: 6))
                    let sy = Int16(bitPattern: payload.readBigEndian(at: 8))
                    onMouseInput?(action, button, dx, dy, sx, sy, peerIp, peerPort, deviceId)
                }
            } else if hdr.channel == .control && hdr.msgType == ControlMsg.disconnect {
                onPeerDisconnected?(deviceId)
            } else if hdr.channel == .control && hdr.msgType == ControlMsg.clipboardSync && !payload.isEmpty {
                if payload.count <= Self.maxClipboardBytes, let text = String(data: payload, encoding: .utf8) {
                    onClipboardSync?(text, deviceId)
                }
            } else if hdr.channel == .control && hdr.msgType == ControlMsg.versionInfo && !payload.isEmpty && payload.count <= 32 {
                if let peerVer = String(data: payload, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !peerVer.isEmpty {
                    onPeerVersion?(peerVer, deviceId)
                }
                if let replyPayload = localAppVersion.data(using: .utf8), !replyPayload.isEmpty {
                    let ts = (DispatchTime.now().uptimeNanoseconds - startTimeNs) / 1000
                    sendEncryptedUdpControl(msgType: ControlMsg.versionInfo, payload: replyPayload, ts: ts, to: &srcAddr, len: srcLen, fd: fd, key: kOut, deviceId: deviceId)
                }
            } else if hdr.channel == .control && hdr.msgType == ControlMsg.entitlement {
                handleEntitlement(deviceId: deviceId, payload: payload)
            } else if hdr.channel == .control && hdr.msgType == ControlMsg.clockSyncPing && payload.count >= 8 {
                onClockPing?(peerIp, peerPort, deviceId)
                let t1: UInt64 = payload.readBigEndian(at: 0)
                let t2 = (DispatchTime.now().uptimeNanoseconds - startTimeNs) / 1000
                let t3 = (DispatchTime.now().uptimeNanoseconds - startTimeNs) / 1000
                let pong = ClockSyncPong(t1: t1, t2: t2, t3: t3).encode()
                sendEncryptedUdpControl(msgType: ControlMsg.clockSyncPong, payload: pong, ts: t3, to: &srcAddr, len: srcLen, fd: fd, key: kOut, deviceId: deviceId)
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
        key: SymmetricKey,
        deviceId: String
    ) {
        guard let seq = nextTxSeq(deviceId: deviceId) else { return }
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
        let clean = str.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : String(clean.prefix(48))
    }

    private static func normalizeIp(_ raw: String) -> String {
        let stripped = raw.split(separator: "%").first.map(String.init) ?? raw
        if stripped.lowercased().hasPrefix("::ffff:") {
            return String(stripped.dropFirst(7))
        }
        return stripped
    }

    private static func extractEndpoint(from storage: inout sockaddr_storage, len: socklen_t) -> (String, UInt16) {
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        var serv = [CChar](repeating: 0, count: Int(NI_MAXSERV))
        let res = withUnsafePointer(to: &storage) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                getnameinfo(sa, len, &host, socklen_t(host.count), &serv, socklen_t(serv.count), NI_NUMERICHOST | NI_NUMERICSERV)
            }
        }
        let ip = res == 0 ? normalizeIp(String(cString: host)) : "peer"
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
        let redBright = CGColor(red: 229/255, green: 57/255, blue: 53/255, alpha: 1)
        let indigo = CGColor(red: 61/255, green: 52/255, blue: 139/255, alpha: 1)

        for my in 0..<w {
            for mx in 0..<w {
                let lum = raw[(my * w + mx) * 4]
                if lum >= 128 { continue }
                let cx = (CGFloat(mx + quiet) + 0.5) * scale
                let cy = (CGFloat(my + quiet) + 0.5) * scale
                if hypot(cx - center, cy - center) < rHalo + scale * 0.45 { continue }

                let isFinder = (mx < 7 && my < 7) || (mx >= w - 7 && my < 7) || (mx < 7 && my >= w - 7)
                ctx.setFillColor(obsidian)
                if isFinder {
                    ctx.fill(CGRect(x: CGFloat(mx + quiet) * scale, y: CGFloat(my + quiet) * scale, width: scale, height: scale))
                } else {
                    let r = scale * 0.43
                    ctx.fillEllipse(in: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2))
                }
            }
        }

        // Center emblem: GamePad logo tile (indigo rounded square,
        // white D-pad, red button) inside a white halo.
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: center - rHalo, y: center - rHalo, width: rHalo * 2, height: rHalo * 2))

        let r = rBall
        let tile = CGRect(x: center - r, y: center - r, width: r * 2, height: r * 2)
        ctx.setFillColor(indigo)
        ctx.addPath(CGPath(roundedRect: tile, cornerWidth: r * 0.45, cornerHeight: r * 0.45, transform: nil))
        ctx.fillPath()

        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: center - 0.62 * r, y: center - 0.14 * r, width: 0.84 * r, height: 0.28 * r))
        ctx.fill(CGRect(x: center - 0.34 * r, y: center - 0.42 * r, width: 0.28 * r, height: 0.84 * r))

        ctx.setFillColor(redBright)
        let btnR = 0.18 * r
        ctx.fillEllipse(in: CGRect(x: center + 0.52 * r - btnR, y: center - btnR, width: btnR * 2, height: btnR * 2))

        guard let finalCG = ctx.makeImage() else { return nil }
        return NSImage(cgImage: finalCG, size: NSSize(width: pxW, height: pxW))
    }
}
#endif
