import AppKit
import CoreImage
import CryptoKit
import Darwin
import Foundation
import Network

public final class HostDiscoveryAdvertiser: NSObject, ObservableObject {
    public static let bonjourServiceType = "_pokepad._tcp"

    @Published public private(set) var isBonjourAdvertising = false
    @Published public private(set) var currentPin: String = ""
    @Published public private(set) var qrImage: NSImage?
    @Published public private(set) var qrPayload: String = ""
    @Published public private(set) var lanIp: String = "127.0.0.1"
    @Published public private(set) var listeningPort: UInt16 = 47890

    public var onPaired: ((SymmetricKey, String, String?) -> Void)?
    public var onGamepadInput: ((GamepadState, UInt64, String, UInt16) -> Void)?
    public var onMouseInput: ((UInt8, UInt8, Int16, Int16, Int16, Int16, String, UInt16) -> Void)?
    public var onClockPing: ((String, UInt16) -> Void)?
    public var onClipboardSync: ((String) -> Void)?
    public var onPeerDisconnected: (() -> Void)?
    public var onDecryptError: ((String) -> Void)?

    public override init() {
        super.init()
        regeneratePairingCode()
    }

    private var tcpListener: NWListener?
    private let netQueue = DispatchQueue(label: "com.pokepad.host.net", qos: .userInitiated)
    private let udpQueue = DispatchQueue(label: "com.pokepad.host.udp", qos: .userInteractive)
    private let stateLock = NSLock()
    private var activeSessionKey: SymmetricKey?
    private var activePin: String = ""
    private var udpSocketFd: Int32 = -1
    private var udpRunning = false
    private var lastPeerAddrData: Data?
    private var txControlSeq: UInt64 = 100
    private var pinFailures: [String: (count: Int, lockedUntil: Date)] = [:]
    private let startTimeNs = DispatchTime.now().uptimeNanoseconds

    public func start(port: UInt16 = 47890, hostName: String = Host.current().localizedName ?? "Mac") {
        stop()
        regeneratePairingCode(hostName: hostName)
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
        activeSessionKey = nil
        lastPeerAddrData = nil
        stateLock.unlock()
    }

    public func restoreSessionKey(_ keyData: Data) {
        guard keyData.count == 32 else { return }
        stateLock.lock()
        activeSessionKey = SymmetricKey(data: keyData)
        stateLock.unlock()
    }

    public func sendDisconnectNotice() {
        stateLock.lock()
        let fd = udpSocketFd
        let key = activeSessionKey
        let peerData = lastPeerAddrData
        txControlSeq &+= 1
        let seq = txControlSeq
        stateLock.unlock()

        guard fd >= 0, let peerData, peerData.count == MemoryLayout<sockaddr_storage>.size else { return }
        let ts = (DispatchTime.now().uptimeNanoseconds - startTimeNs) / 1000
        let flags: UInt8 = key != nil ? ProtocolConstants.flagEncrypted : 0
        let hdr = PacketHeader(
            channel: .control,
            msgType: ControlMsg.disconnect,
            flags: flags,
            sequence: seq,
            timestampUs: ts,
            payloadLen: 0
        ).encode()
        var wire = Data(capacity: 48)
        wire.append(hdr)
        if let key,
           let nonce = try? CryptoEngine.buildNonce(channel: .control, direction: .macToPhone, sequence: seq),
           let sealed = try? CryptoEngine.encrypt(key: key, nonce: nonce, plaintext: Data(), aad: hdr) {
            wire.append(sealed)
        }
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

    public func regeneratePairingCode(hostName: String = Host.current().localizedName ?? "Mac") {
        let pin = String(format: "%06d", Int.random(in: 0...999_999))
        let localIp = Self.localWifiIpv4() ?? "127.0.0.1"
        stateLock.lock()
        activePin = pin
        stateLock.unlock()
        DispatchQueue.main.async {
            self.currentPin = pin
            self.lanIp = localIp
            let encodedName = hostName.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "Mac"
            let port = self.listeningPort == 0 ? 47890 : self.listeningPort
            let payload = "pokepad://pair?name=\(encodedName)&host=\(localIp)&port=\(port)&pin=\(pin)"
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
            let addrFamily = sa.pointee.sa_family
            if addrFamily == UInt8(AF_INET) {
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
            let listener = try NWListener(using: .tcp, on: nwPort)
            listener.service = NWListener.Service(name: hostName, type: Self.bonjourServiceType)
            listener.stateUpdateHandler = { [weak self] state in
                DispatchQueue.main.async {
                    switch state {
                    case .ready:
                        self?.isBonjourAdvertising = true
                        self?.listeningPort = listener.port?.rawValue ?? port
                    case .failed, .cancelled:
                        self?.isBonjourAdvertising = false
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
            DispatchQueue.main.async {
                self.isBonjourAdvertising = false
            }
        }
    }

    private func handleTcpConnection(_ connection: NWConnection) {
        let peerIp: String = {
            if case let .hostPort(host, _) = connection.endpoint {
                return "\(host)".split(separator: "%").first.map(String.init) ?? "peer"
            }
            return "peer"
        }()
        connection.start(queue: netQueue)
        readTcpFrame(connection) { [weak self] req in
            guard let self, let req, req.count >= ProtocolConstants.headerSize + 32,
                  let hdr = try? PacketHeader.decode(from: req),
                  hdr.msgType == ControlMsg.pairRequest else {
                connection.cancel()
                return
            }
            if !self.allowPinAttempt(for: peerIp) {
                connection.cancel()
                HostLogger.shared.log("Pairing rate-limited for \(peerIp)", level: .warn)
                return
            }
            let clientPub = req.subdata(in: ProtocolConstants.headerSize..<(ProtocolConstants.headerSize + 32))
            let deviceName = Self.parseDeviceName(from: req)
            let hostPriv = CryptoEngine.generateX25519KeyPair()
            let hostPub = hostPriv.publicKey.rawRepresentation
            var saltBytes = [UInt8](repeating: 0, count: 16)
            for i in 0..<16 { saltBytes[i] = UInt8.random(in: 0...255) }
            let salt = Data(saltBytes)

            self.stateLock.lock()
            let pin = self.activePin
            self.stateLock.unlock()

            guard let secret = try? CryptoEngine.computeSharedSecret(privateKey: hostPriv, peerPublicKeyData: clientPub) else {
                connection.cancel()
                return
            }
            let derived = CryptoEngine.deriveSessionKey(sharedSecret: secret, salt: salt, pin: pin)
            let hostProof = CryptoEngine.computePairingProof(sessionKey: derived, roleLabel: "host", clientPub: clientPub, hostPub: hostPub)

            var chPayload = Data(capacity: 80)
            chPayload.append(hostPub)
            chPayload.append(salt)
            chPayload.append(hostProof)
            let chHdr = PacketHeader(
                channel: .control,
                msgType: ControlMsg.pairChallenge,
                flags: 0,
                sequence: 1,
                timestampUs: 0,
                payloadLen: 80
            ).encode()

            self.writeTcpFrame(connection, header: chHdr, payload: chPayload) { okSend in
                guard okSend else {
                    connection.cancel()
                    return
                }
                self.readTcpFrame(connection) { ver in
                    guard let ver, ver.count >= ProtocolConstants.headerSize + 32 else {
                        connection.cancel()
                        return
                    }
                    let clientProof = ver.subdata(in: ProtocolConstants.headerSize..<(ProtocolConstants.headerSize + 32))
                    let expected = CryptoEngine.computePairingProof(sessionKey: derived, roleLabel: "client", clientPub: clientPub, hostPub: hostPub)
                    let ok = clientProof == expected
                    let resHdr = PacketHeader(
                        channel: .control,
                        msgType: ControlMsg.pairResult,
                        flags: 0,
                        sequence: 2,
                        timestampUs: 0,
                        payloadLen: 1
                    ).encode()
                    self.writeTcpFrame(connection, header: resHdr, payload: Data([ok ? 0 : 1])) { _ in
                        connection.cancel()
                    }
                    if ok {
                        self.stateLock.lock()
                        self.activeSessionKey = derived
                        self.pinFailures.removeValue(forKey: peerIp)
                        self.stateLock.unlock()
                        self.onPaired?(derived, peerIp, deviceName)
                    } else {
                        self.recordPinFailure(for: peerIp)
                        HostLogger.shared.log("Pairing rejected (bad PIN) from \(peerIp)", level: .warn)
                    }
                }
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

    private func startUdpServer(port: UInt16) {
        let fd = socket(AF_INET, SOCK_DGRAM, 0)
        guard fd >= 0 else {
            HostLogger.shared.log("UDP socket creation failed", level: .error)
            return
        }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, &yes, socklen_t(MemoryLayout<Int32>.size))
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
            close(fd)
            HostLogger.shared.log("UDP bind error on port \(port)", level: .error)
            return
        }

        stateLock.lock()
        udpSocketFd = fd
        udpRunning = true
        stateLock.unlock()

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
        var pongSeq: UInt64 = 0
        while true {
            stateLock.lock()
            let running = udpRunning
            let key = activeSessionKey
            stateLock.unlock()
            if !running { break }

            var srcAddr = sockaddr_storage()
            var srcLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
            let n = withUnsafeMutablePointer(to: &srcAddr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                    recvfrom(fd, &buf, buf.count, 0, saPtr, &srcLen)
                }
            }
            if n < ProtocolConstants.headerSize { continue }

            let pktData = Data(buf[0..<n])
            guard let hdr = try? PacketHeader.decode(from: pktData) else { continue }
            let (peerIp, peerPort) = Self.extractEndpoint(from: &srcAddr, len: srcLen)

            let isEnc = (hdr.flags & ProtocolConstants.flagEncrypted) != 0
            guard isEnc, let key else {
                onDecryptError?(peerIp)
                continue
            }
            let aad = pktData.prefix(ProtocolConstants.headerSize)
            let ct = pktData.dropFirst(ProtocolConstants.headerSize)
            guard let nonce = try? CryptoEngine.buildNonce(channel: hdr.channel, direction: .phoneToMac, sequence: hdr.sequence),
                  let payload = try? CryptoEngine.decrypt(key: key, nonce: nonce, ciphertextWithTag: Data(ct), aad: aad) else {
                onDecryptError?(peerIp)
                continue
            }

            let peerStorageData = withUnsafeBytes(of: srcAddr) { Data($0) }
            stateLock.lock()
            lastPeerAddrData = peerStorageData
            stateLock.unlock()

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
                if let text = String(data: payload, encoding: .utf8) {
                    onClipboardSync?(text)
                }
            } else if hdr.channel == .control && hdr.msgType == ControlMsg.clockSyncPing && payload.count >= 8 {
                onClockPing?(peerIp, peerPort)
                let t1: UInt64 = payload.readBigEndian(at: 0)
                let t2 = (DispatchTime.now().uptimeNanoseconds - startTimeNs) / 1000
                let t3 = (DispatchTime.now().uptimeNanoseconds - startTimeNs) / 1000
                pongSeq &+= 1
                let pong = ClockSyncPong(t1: t1, t2: t2, t3: t3).encode()
                let flags = ProtocolConstants.flagEncrypted
                let pongHdr = PacketHeader(
                    channel: .control,
                    msgType: ControlMsg.clockSyncPong,
                    flags: flags,
                    sequence: pongSeq,
                    timestampUs: t3,
                    payloadLen: UInt16(pong.count)
                ).encode()
                var wire = Data(capacity: 64)
                wire.append(pongHdr)
                if let nonce = try? CryptoEngine.buildNonce(channel: .control, direction: .macToPhone, sequence: pongSeq),
                   let sealed = try? CryptoEngine.encrypt(key: key, nonce: nonce, plaintext: pong, aad: pongHdr) {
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
        }
    }

    private func allowPinAttempt(for ip: String) -> Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        guard let entry = pinFailures[ip] else { return true }
        if Date() >= entry.lockedUntil {
            pinFailures.removeValue(forKey: ip)
            return true
        }
        return entry.count < 5
    }

    private func recordPinFailure(for ip: String) {
        stateLock.lock()
        defer { stateLock.unlock() }
        let prev = pinFailures[ip]?.count ?? 0
        let next = prev + 1
        let lockUntil = next >= 5 ? Date().addingTimeInterval(30) : Date.distantPast
        pinFailures[ip] = (next, lockUntil)
    }

    private static func parseDeviceName(from req: Data) -> String? {
        let base = ProtocolConstants.headerSize + 32
        guard req.count >= base + 2 else { return nil }
        let nameLen = Int(req.readBigEndian(at: base) as UInt16)
        guard nameLen > 0, req.count >= base + 2 + nameLen else { return nil }
        let slice = req.subdata(in: (base + 2)..<(base + 2 + nameLen))
        guard let str = String(data: slice, encoding: .utf8) else { return nil }
        let clean = str.trimmingCharacters(in: .whitespacesAndNewlines)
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
        let pokeGold = CGColor(red: 1, green: 202/255, blue: 40/255, alpha: 1)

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
        ctx.setFillColor(pokeGold)
        ctx.fillEllipse(in: CGRect(x: center - btnCore, y: center - btnCore, width: btnCore * 2, height: btnCore * 2))

        guard let finalCG = ctx.makeImage() else { return nil }
        return NSImage(cgImage: finalCG, size: NSSize(width: pxW, height: pxW))
    }
}
