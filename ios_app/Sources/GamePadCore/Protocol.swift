import Foundation

public enum ProtocolConstants {
    public static let defaultHostPort: Int = 47890
    public static let magic: UInt16 = 0x504B // "PK"
    public static let version: UInt8 = 0x02
    public static let headerSize = 24
    public static let aeadTagSize = 16
    public static let maxFrameSize = 65536

    public static let flagEncrypted: UInt8 = 0x01
    public static let flagKeyframeOrSync: UInt8 = 0x02
    public static let flagAckRequested: UInt8 = 0x08

    public static let authModePin: UInt8 = 0x00
    public static let authModeQrSecret: UInt8 = 0x01

    /// Cap for the entitlement payload (`leaseBody + "\n" + sigHex`).
    public static let maxEntitlementPayloadBytes = 512
}

public enum Channel: UInt8, Sendable {
    case control = 0x01
    case input = 0x02
}

public enum ControlMsg {
    public static let hello: UInt8 = 0x01
    public static let pairRequest: UInt8 = 0x02
    public static let pairChallenge: UInt8 = 0x03
    public static let pairVerify: UInt8 = 0x04
    public static let pairResult: UInt8 = 0x05
    public static let clockSyncPing: UInt8 = 0x06
    public static let clockSyncPong: UInt8 = 0x07
    public static let sessionHello: UInt8 = 0x08
    public static let sessionChallenge: UInt8 = 0x09
    public static let sessionFinish: UInt8 = 0x0A
    public static let heartbeat: UInt8 = 0x0B
    public static let disconnect: UInt8 = 0x0C
    public static let clipboardSync: UInt8 = 0x0E
    public static let versionInfo: UInt8 = 0x0F
    /// Signed lease presentation; encrypted channel only. Payload is
    /// `leaseBody + "\n" + sigHex`, or empty to clear a prior lease.
    public static let entitlement: UInt8 = 0x10
}

public enum InputMsg {
    public static let gamepadState: UInt8 = 0x01
    public static let touchEvent: UInt8 = 0x02
    public static let mouseEvent: UInt8 = 0x03
    public static let keyEvent: UInt8 = 0x04
    public static let macroTrigger: UInt8 = 0x05
}

public enum ButtonMask {
    public static let a: UInt32          = 1 << 0
    public static let b: UInt32          = 1 << 1
    public static let x: UInt32          = 1 << 2
    public static let y: UInt32          = 1 << 3
    public static let l: UInt32          = 1 << 4
    public static let r: UInt32          = 1 << 5
    public static let zl: UInt32         = 1 << 6
    public static let zr: UInt32         = 1 << 7
    public static let start: UInt32      = 1 << 8
    public static let select: UInt32     = 1 << 9
    public static let home: UInt32       = 1 << 10
    public static let dpadUp: UInt32     = 1 << 11
    public static let dpadDown: UInt32   = 1 << 12
    public static let dpadLeft: UInt32   = 1 << 13
    public static let dpadRight: UInt32  = 1 << 14
    public static let l3: UInt32         = 1 << 15
    public static let r3: UInt32         = 1 << 16
    public static let saveState: UInt32  = 1 << 17
    public static let loadState: UInt32  = 1 << 18
    public static let screenshot: UInt32 = 1 << 19
    public static let menu: UInt32       = 1 << 20
}

public enum ProtocolError: Error, Equatable {
    case bufferTooShort
    case invalidMagic(UInt16)
    case unsupportedVersion(UInt8)
    case unknownChannel(UInt8)
    case frameOutOfBounds(Int)
}

/// 128-packet sliding replay window (accepts seq >= 1, rejects 0 / duplicates / stale).
public struct ReplayWindow: Sendable {
    private var highest: UInt64 = 0
    private var lowMask: UInt64 = 0
    private var highMask: UInt64 = 0

    public init() {}

    public mutating func checkAndAccept(_ seq: UInt64) -> Bool {
        guard seq > 0 else { return false }
        if highest == 0 {
            highest = seq
            lowMask = 1
            highMask = 0
            return true
        }
        if seq > highest {
            let shift = seq - highest
            if shift >= 128 {
                lowMask = 1
                highMask = 0
            } else if shift >= 64 {
                highMask = (lowMask << (shift - 64))
                lowMask = 1
            } else {
                highMask = (highMask << shift) | (lowMask >> (64 - shift))
                lowMask = (lowMask << shift) | 1
            }
            highest = seq
            return true
        }
        let delta = highest - seq
        guard delta < 128 else { return false }
        if delta < 64 {
            let bit = UInt64(1) << delta
            if (lowMask & bit) != 0 { return false }
            lowMask |= bit
        } else {
            let bit = UInt64(1) << (delta - 64)
            if (highMask & bit) != 0 { return false }
            highMask |= bit
        }
        return true
    }

    public mutating func reset() {
        highest = 0
        lowMask = 0
        highMask = 0
    }
}

public struct PacketHeader: Equatable, Sendable {
    public let channel: Channel
    public let msgType: UInt8
    public let flags: UInt8
    public let sequence: UInt64
    public let timestampUs: UInt64
    public let payloadLen: UInt16

    public init(
        channel: Channel,
        msgType: UInt8,
        flags: UInt8,
        sequence: UInt64,
        timestampUs: UInt64,
        payloadLen: UInt16
    ) {
        self.channel = channel
        self.msgType = msgType
        self.flags = flags
        self.sequence = sequence
        self.timestampUs = timestampUs
        self.payloadLen = payloadLen
    }

    public func encode() -> Data {
        var data = Data(capacity: ProtocolConstants.headerSize)
        data.appendBigEndian(ProtocolConstants.magic)
        data.append(ProtocolConstants.version)
        data.append(channel.rawValue)
        data.append(msgType)
        data.append(flags)
        data.appendBigEndian(sequence)
        data.appendBigEndian(timestampUs)
        data.appendBigEndian(payloadLen)
        return data
    }

    public static func decode(from data: Data, offset: Int = 0) throws -> PacketHeader {
        guard offset >= 0, data.count - offset >= ProtocolConstants.headerSize else {
            throw ProtocolError.bufferTooShort
        }
        let base = data.startIndex + offset
        let magic: UInt16 = data.readBigEndian(at: offset)
        guard magic == ProtocolConstants.magic else {
            throw ProtocolError.invalidMagic(magic)
        }
        let version = data[base + 2]
        guard version == ProtocolConstants.version else {
            throw ProtocolError.unsupportedVersion(version)
        }
        let chRaw = data[base + 3]
        guard let channel = Channel(rawValue: chRaw) else {
            throw ProtocolError.unknownChannel(chRaw)
        }
        return PacketHeader(
            channel: channel,
            msgType: data[base + 4],
            flags: data[base + 5],
            sequence: data.readBigEndian(at: offset + 6),
            timestampUs: data.readBigEndian(at: offset + 14),
            payloadLen: data.readBigEndian(at: offset + 22)
        )
    }
}

public struct GamepadState: Equatable, Sendable {
    public static let size = 16

    public var buttons: UInt32
    public var leftStickX: Int16
    public var leftStickY: Int16
    public var rightStickX: Int16
    public var rightStickY: Int16
    public var leftTrigger: UInt8
    public var rightTrigger: UInt8
    public var specialFlags: UInt16

    public init(
        buttons: UInt32 = 0,
        leftStickX: Int16 = 0,
        leftStickY: Int16 = 0,
        rightStickX: Int16 = 0,
        rightStickY: Int16 = 0,
        leftTrigger: UInt8 = 0,
        rightTrigger: UInt8 = 0,
        specialFlags: UInt16 = 0
    ) {
        self.buttons = buttons
        self.leftStickX = leftStickX
        self.leftStickY = leftStickY
        self.rightStickX = rightStickX
        self.rightStickY = rightStickY
        self.leftTrigger = leftTrigger
        self.rightTrigger = rightTrigger
        self.specialFlags = specialFlags
    }

    public func encode() -> Data {
        var data = Data(capacity: Self.size)
        data.appendBigEndian(buttons)
        data.appendBigEndian(UInt16(bitPattern: leftStickX))
        data.appendBigEndian(UInt16(bitPattern: leftStickY))
        data.appendBigEndian(UInt16(bitPattern: rightStickX))
        data.appendBigEndian(UInt16(bitPattern: rightStickY))
        data.append(leftTrigger)
        data.append(rightTrigger)
        data.appendBigEndian(specialFlags)
        return data
    }

    public static func decode(from data: Data, offset: Int = 0) throws -> GamepadState {
        guard offset >= 0, data.count - offset >= Self.size else {
            throw ProtocolError.bufferTooShort
        }
        let base = data.startIndex + offset
        return GamepadState(
            buttons: data.readBigEndian(at: offset),
            leftStickX: Int16(bitPattern: data.readBigEndian(at: offset + 4)),
            leftStickY: Int16(bitPattern: data.readBigEndian(at: offset + 6)),
            rightStickX: Int16(bitPattern: data.readBigEndian(at: offset + 8)),
            rightStickY: Int16(bitPattern: data.readBigEndian(at: offset + 10)),
            leftTrigger: data[base + 12],
            rightTrigger: data[base + 13],
            specialFlags: data.readBigEndian(at: offset + 14)
        )
    }
}

public struct ClockSyncPong: Equatable, Sendable {
    public static let size = 24
    public let t1: UInt64
    public let t2: UInt64
    public let t3: UInt64

    public init(t1: UInt64, t2: UInt64, t3: UInt64) {
        self.t1 = t1
        self.t2 = t2
        self.t3 = t3
    }

    public func encode() -> Data {
        var data = Data(capacity: Self.size)
        data.appendBigEndian(t1)
        data.appendBigEndian(t2)
        data.appendBigEndian(t3)
        return data
    }

    public static func decode(from data: Data, offset: Int = 0) throws -> ClockSyncPong {
        guard offset >= 0, data.count - offset >= Self.size else {
            throw ProtocolError.bufferTooShort
        }
        return ClockSyncPong(
            t1: data.readBigEndian(at: offset),
            t2: data.readBigEndian(at: offset + 8),
            t3: data.readBigEndian(at: offset + 16)
        )
    }
}

/// TCP u32 big-endian frame framing helper.
public enum TcpFraming {
    public static func encodeFrame(_ payload: Data) throws -> Data {
        guard payload.count >= ProtocolConstants.headerSize,
              payload.count <= ProtocolConstants.maxFrameSize else {
            throw ProtocolError.frameOutOfBounds(payload.count)
        }
        var out = Data(capacity: 4 + payload.count)
        out.appendBigEndian(UInt32(payload.count))
        out.append(payload)
        return out
    }
}

/// Parses `gamepad://pair?v=2&name=<name>&host=<ip>&port=<port>&secret=<32hex>`
public struct QrPairingPayload: Equatable, Sendable {
    public let name: String
    public let host: String?
    public let port: Int
    public let secretHex: String

    public init(name: String, host: String?, port: Int, secretHex: String) {
        self.name = name
        self.host = host
        self.port = port
        self.secretHex = secretHex
    }

    public static func parse(_ raw: String) -> QrPairingPayload? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let comps = URLComponents(string: trimmed),
              comps.scheme?.lowercased() == "gamepad",
              comps.host?.lowercased() == "pair" else {
            return nil
        }
        var params: [String: String] = [:]
        for item in comps.queryItems ?? [] {
            if let value = item.value {
                params[item.name] = value
            }
        }
        guard params["v"] == "2",
              let secret = params["secret"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              secret.count == 32,
              secret.allSatisfy({ $0.isHexDigit }) else {
            return nil
        }
        let name = params["name"].flatMap { $0.isEmpty ? nil : $0 } ?? "Host"
        let host = params["host"].flatMap { $0.isEmpty ? nil : $0 }
        let port = params["port"].flatMap { Int($0) }.flatMap { (1...65535).contains($0) ? $0 : nil }
            ?? ProtocolConstants.defaultHostPort
        return QrPairingPayload(
            name: name,
            host: host,
            port: port,
            secretHex: secret.lowercased()
        )
    }

    public func secretBytes() -> Data? {
        Data(hexString: secretHex)
    }
}

public extension Data {
    mutating func appendBigEndian<T: FixedWidthInteger>(_ value: T) {
        var be = value.bigEndian
        Swift.withUnsafeBytes(of: &be) { append(contentsOf: $0) }
    }

    func readBigEndian<T: FixedWidthInteger>(at offset: Int) -> T {
        var value: T = 0
        let base = startIndex + offset
        _ = Swift.withUnsafeMutableBytes(of: &value) { dest in
            copyBytes(to: dest, from: base..<(base + MemoryLayout<T>.size))
        }
        return T(bigEndian: value)
    }

    init?(hexString: String) {
        let s = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count % 2 == 0 else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(s.count / 2)
        var idx = s.startIndex
        while idx < s.endIndex {
            let next = s.index(idx, offsetBy: 2)
            guard let b = UInt8(s[idx..<next], radix: 16) else { return nil }
            bytes.append(b)
            idx = next
        }
        self.init(bytes)
    }

    func hexEncodedString() -> String {
        map { String(format: "%02x", $0) }.joined()
    }
}
