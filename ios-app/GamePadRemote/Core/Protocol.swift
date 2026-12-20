import Foundation

public enum ProtocolConstants {
    public static let magic: UInt16 = 0x504B // "PK"
    public static let version: UInt8 = 0x02
    public static let headerSize = 24
    public static let aeadTagSize = 16

    public static let flagEncrypted: UInt8 = 0x01
    public static let flagKeyframeOrSync: UInt8 = 0x02
    public static let flagAckRequested: UInt8 = 0x08

    public static let authModePin: UInt8 = 0x00
    public static let authModeQrSecret: UInt8 = 0x01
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
}

public enum InputMsg {
    public static let gamepadState: UInt8 = 0x01
    public static let touchEvent: UInt8 = 0x02
    public static let mouseEvent: UInt8 = 0x03
    public static let keyEvent: UInt8 = 0x04
    public static let macroTrigger: UInt8 = 0x05
}

public enum ButtonMask {
    public static let a: UInt32 = 1 << 0
    public static let b: UInt32 = 1 << 1
    public static let x: UInt32 = 1 << 2
    public static let y: UInt32 = 1 << 3
    public static let l: UInt32 = 1 << 4
    public static let r: UInt32 = 1 << 5
    public static let zl: UInt32 = 1 << 6
    public static let zr: UInt32 = 1 << 7
    public static let start: UInt32 = 1 << 8
    public static let select: UInt32 = 1 << 9
    public static let home: UInt32 = 1 << 10
    public static let dpadUp: UInt32 = 1 << 11
    public static let dpadDown: UInt32 = 1 << 12
    public static let dpadLeft: UInt32 = 1 << 13
    public static let dpadRight: UInt32 = 1 << 14
    public static let l3: UInt32 = 1 << 15
    public static let r3: UInt32 = 1 << 16
    public static let saveState: UInt32 = 1 << 17
    public static let loadState: UInt32 = 1 << 18
    public static let screenshot: UInt32 = 1 << 19
    public static let menu: UInt32 = 1 << 20
}

public enum ProtocolError: Error, Equatable {
    case bufferTooShort
    case invalidMagic(UInt16)
    case unsupportedVersion(UInt8)
    case unknownChannel(UInt8)
}

/// 128-packet sliding replay window (accepts seq >= 1, rejects 0 / duplicates / stale).
public struct ReplayWindow: Sendable {
    private var highest: UInt64 = 0
    private var lowMask: UInt64 = 0
    private var highMask: UInt64 = 0

    public init() {}

    public mutating func reset() {
        highest = 0
        lowMask = 0
        highMask = 0
    }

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
                highMask = lowMask << (shift - 64)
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

    public let buttons: UInt32
    public let leftStickX: Int16
    public let leftStickY: Int16
    public let rightStickX: Int16
    public let rightStickY: Int16
    public let leftTrigger: UInt8
    public let rightTrigger: UInt8
    public let specialFlags: UInt16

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

public struct TouchEventPayload: Equatable, Sendable {
    public static let size = 6
    public static let actionDown: UInt8 = 0
    public static let actionMove: UInt8 = 1
    public static let actionUp: UInt8 = 2
    public static let actionCancel: UInt8 = 3

    public let action: UInt8
    public let pointerId: UInt8
    public let xNorm: UInt16
    public let yNorm: UInt16

    public init(action: UInt8, pointerId: UInt8, xNorm: UInt16, yNorm: UInt16) {
        self.action = action
        self.pointerId = pointerId
        self.xNorm = xNorm
        self.yNorm = yNorm
    }

    public func encode() -> Data {
        var data = Data(capacity: Self.size)
        data.append(action)
        data.append(pointerId)
        data.appendBigEndian(xNorm)
        data.appendBigEndian(yNorm)
        return data
    }

    public static func decode(from data: Data, offset: Int = 0) throws -> TouchEventPayload {
        guard offset >= 0, data.count - offset >= Self.size else {
            throw ProtocolError.bufferTooShort
        }
        let base = data.startIndex + offset
        return TouchEventPayload(
            action: data[base],
            pointerId: data[base + 1],
            xNorm: data.readBigEndian(at: offset + 2),
            yNorm: data.readBigEndian(at: offset + 4)
        )
    }
}

public struct MouseEventPayload: Equatable, Sendable {
    public static let size = 10

    public let action: UInt8
    public let button: UInt8
    public let dx: Int16
    public let dy: Int16
    public let scrollX: Int16
    public let scrollY: Int16

    public init(action: UInt8, button: UInt8, dx: Int16, dy: Int16, scrollX: Int16, scrollY: Int16) {
        self.action = action
        self.button = button
        self.dx = dx
        self.dy = dy
        self.scrollX = scrollX
        self.scrollY = scrollY
    }

    public func encode() -> Data {
        var data = Data(capacity: Self.size)
        data.append(action)
        data.append(button)
        data.appendBigEndian(UInt16(bitPattern: dx))
        data.appendBigEndian(UInt16(bitPattern: dy))
        data.appendBigEndian(UInt16(bitPattern: scrollX))
        data.appendBigEndian(UInt16(bitPattern: scrollY))
        return data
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

    public func computeRttUs(t4: UInt64) -> UInt64 {
        let total = t4 >= t1 ? (t4 - t1) : 0
        let proc = t3 >= t2 ? (t3 - t2) : 0
        return total >= proc ? (total - proc) : 0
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

    var hexString: String {
        map { String(format: "%02x", $0) }.joined()
    }

    init?(hexString: String) {
        let clean = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count % 2 == 0 else { return nil }
        var bytes = [UInt8]()
        bytes.reserveCapacity(clean.count / 2)
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2)
            guard let byte = UInt8(clean[idx..<next], radix: 16) else { return nil }
            bytes.append(byte)
            idx = next
        }
        self.init(bytes)
    }
}
