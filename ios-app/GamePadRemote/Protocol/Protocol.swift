import Foundation

/// Wire constants for GamePad Protocol v2. Every value here is traced to
/// `protocol/PROTOCOL.md` and the Android client (`Protocol.kt`); the Mac and
/// Windows hosts implement the same numbers. Do not change them in isolation.
public enum ProtocolConstants {
    public static let magic: UInt16 = 0x504B // "PK"
    public static let version: UInt8 = 0x02
    public static let headerSize = 24
    public static let aeadTagSize = 16
    public static let defaultPort: UInt16 = 47890
    public static let bonjourServiceType = "_gamepad._tcp"
    /// Hosts receive UDP into a 2048-byte buffer, so a clipboard payload above
    /// 2048 - 24 (header) - 16 (tag) = 2008 bytes is truncated host-side and
    /// fails AEAD verification. Cap sends at the effective limit.
    public static let maxClipboardBytes = 2008
    public static let maxDeviceNameBytes = 48
    public static let maxTcpFrameBytes = 65_536

    public static let flagEncrypted: UInt8 = 0x01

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
    case invalidMagic
    case unsupportedVersion(UInt8)
    case unknownChannel(UInt8)
    case invalidPayloadLength
}

extension Data {
    public mutating func appendBigEndian(_ value: UInt16) {
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8(value & 0xFF))
    }

    public mutating func appendBigEndian(_ value: UInt32) {
        append(UInt8((value >> 24) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8(value & 0xFF))
    }

    public mutating func appendBigEndian(_ value: UInt64) {
        for shift in stride(from: 56, through: 0, by: -8) {
            append(UInt8((value >> UInt64(shift)) & 0xFF))
        }
    }

    public mutating func appendBigEndian(_ value: Int16) {
        appendBigEndian(UInt16(bitPattern: value))
    }

    public func readBigEndianUInt16(at offset: Int) -> UInt16 {
        let base = startIndex + offset
        return (UInt16(self[base]) << 8) | UInt16(self[base + 1])
    }

    public func readBigEndianUInt32(at offset: Int) -> UInt32 {
        let base = startIndex + offset
        return (UInt32(self[base]) << 24) | (UInt32(self[base + 1]) << 16)
            | (UInt32(self[base + 2]) << 8) | UInt32(self[base + 3])
    }

    public func readBigEndianUInt64(at offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for i in 0..<8 {
            value = (value << 8) | UInt64(self[startIndex + offset + i])
        }
        return value
    }

    public func readBigEndianInt16(at offset: Int) -> Int16 {
        Int16(bitPattern: readBigEndianUInt16(at: offset))
    }

    public var hexString: String {
        map { String(format: "%02x", $0) }.joined()
    }

    public init?(hexString: String) {
        let trimmed = hexString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count % 2 == 0, !trimmed.isEmpty,
              trimmed.allSatisfy({ $0.isHexDigit }) else { return nil }
        var bytes = Data()
        bytes.reserveCapacity(trimmed.count / 2)
        var index = trimmed.startIndex
        while index < trimmed.endIndex {
            let next = trimmed.index(index, offsetBy: 2)
            guard let byte = UInt8(trimmed[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        self = bytes
    }
}

/// Monotonic microseconds, matching the Android client's `nanoTime()/1000`
/// and the hosts' uptime-based clock-sync timestamps.
public func monotonicMicroseconds() -> UInt64 {
    UInt64(ProcessInfo.processInfo.systemUptime * 1_000_000)
}

public struct PacketHeader: Equatable, Sendable {
    public var channel: Channel
    public var msgType: UInt8
    public var flags: UInt8
    public var sequence: UInt64
    public var timestampUs: UInt64
    public var payloadLen: Int

    public init(
        channel: Channel,
        msgType: UInt8,
        flags: UInt8,
        sequence: UInt64,
        timestampUs: UInt64,
        payloadLen: Int
    ) {
        self.channel = channel
        self.msgType = msgType
        self.flags = flags
        self.sequence = sequence
        self.timestampUs = timestampUs
        self.payloadLen = payloadLen
    }

    public func encoded() -> Data {
        var data = Data(capacity: ProtocolConstants.headerSize)
        data.appendBigEndian(ProtocolConstants.magic)
        data.append(ProtocolConstants.version)
        data.append(channel.rawValue)
        data.append(msgType)
        data.append(flags)
        data.appendBigEndian(sequence)
        data.appendBigEndian(timestampUs)
        data.appendBigEndian(UInt16(clamping: payloadLen))
        return data
    }

    public static func decode(from data: Data) throws -> PacketHeader {
        guard data.count >= ProtocolConstants.headerSize else {
            throw ProtocolError.bufferTooShort
        }
        guard data.readBigEndianUInt16(at: 0) == ProtocolConstants.magic else {
            throw ProtocolError.invalidMagic
        }
        let version = data[data.startIndex + 2]
        guard version == ProtocolConstants.version else {
            throw ProtocolError.unsupportedVersion(version)
        }
        let channelId = data[data.startIndex + 3]
        guard let channel = Channel(rawValue: channelId) else {
            throw ProtocolError.unknownChannel(channelId)
        }
        return PacketHeader(
            channel: channel,
            msgType: data[data.startIndex + 4],
            flags: data[data.startIndex + 5],
            sequence: data.readBigEndianUInt64(at: 6),
            timestampUs: data.readBigEndianUInt64(at: 14),
            payloadLen: Int(data.readBigEndianUInt16(at: 22))
        )
    }
}

public struct GamepadState: Equatable, Sendable {
    public static let size = 16

    public var buttons: UInt32 = 0
    public var leftStickX: Int16 = 0
    public var leftStickY: Int16 = 0
    public var rightStickX: Int16 = 0
    public var rightStickY: Int16 = 0
    public var leftTrigger: UInt8 = 0
    public var rightTrigger: UInt8 = 0
    public var specialFlags: UInt16 = 0

    public init() {}

    public init(
        buttons: UInt32,
        leftStickX: Int16,
        leftStickY: Int16,
        rightStickX: Int16,
        rightStickY: Int16,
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

    public func encoded() -> Data {
        var data = Data(capacity: GamepadState.size)
        data.appendBigEndian(buttons)
        data.appendBigEndian(leftStickX)
        data.appendBigEndian(leftStickY)
        data.appendBigEndian(rightStickX)
        data.appendBigEndian(rightStickY)
        data.append(leftTrigger)
        data.append(rightTrigger)
        data.appendBigEndian(specialFlags)
        return data
    }

    public static func decode(from data: Data) throws -> GamepadState {
        guard data.count >= GamepadState.size else { throw ProtocolError.bufferTooShort }
        return GamepadState(
            buttons: data.readBigEndianUInt32(at: 0),
            leftStickX: data.readBigEndianInt16(at: 4),
            leftStickY: data.readBigEndianInt16(at: 6),
            rightStickX: data.readBigEndianInt16(at: 8),
            rightStickY: data.readBigEndianInt16(at: 10),
            leftTrigger: data[data.startIndex + 12],
            rightTrigger: data[data.startIndex + 13],
            specialFlags: data.readBigEndianUInt16(at: 14)
        )
    }
}

public struct TouchEventPayload: Equatable, Sendable {
    public static let size = 6
    public static let actionDown: UInt8 = 0
    public static let actionMove: UInt8 = 1
    public static let actionUp: UInt8 = 2
    public static let actionCancel: UInt8 = 3

    public var action: UInt8
    public var pointerId: UInt8
    public var xNorm: UInt16
    public var yNorm: UInt16

    public init(action: UInt8, pointerId: UInt8, xNorm: UInt16, yNorm: UInt16) {
        self.action = action
        self.pointerId = pointerId
        self.xNorm = xNorm
        self.yNorm = yNorm
    }

    public func encoded() -> Data {
        var data = Data(capacity: TouchEventPayload.size)
        data.append(action)
        data.append(pointerId)
        data.appendBigEndian(xNorm)
        data.appendBigEndian(yNorm)
        return data
    }

    public static func decode(from data: Data) throws -> TouchEventPayload {
        guard data.count >= TouchEventPayload.size else { throw ProtocolError.bufferTooShort }
        return TouchEventPayload(
            action: data[data.startIndex],
            pointerId: data[data.startIndex + 1],
            xNorm: data.readBigEndianUInt16(at: 2),
            yNorm: data.readBigEndianUInt16(at: 4)
        )
    }
}

public struct MouseEventPayload: Equatable, Sendable {
    public static let size = 10
    /// Host semantics (mac-host InputInjector.postMouseEvent): 0 move,
    /// 1 button down, 2 button up, 3 click, 4 scroll.
    public static let actionMove: UInt8 = 0
    public static let actionDown: UInt8 = 1
    public static let actionUp: UInt8 = 2
    public static let actionClick: UInt8 = 3
    public static let actionScroll: UInt8 = 4
    public static let buttonLeft: UInt8 = 1
    public static let buttonRight: UInt8 = 2
    public static let buttonCenter: UInt8 = 3

    public var action: UInt8
    public var button: UInt8
    public var dx: Int16
    public var dy: Int16
    public var scrollX: Int16
    public var scrollY: Int16

    public init(action: UInt8, button: UInt8, dx: Int16, dy: Int16, scrollX: Int16, scrollY: Int16) {
        self.action = action
        self.button = button
        self.dx = dx
        self.dy = dy
        self.scrollX = scrollX
        self.scrollY = scrollY
    }

    public func encoded() -> Data {
        var data = Data(capacity: MouseEventPayload.size)
        data.append(action)
        data.append(button)
        data.appendBigEndian(dx)
        data.appendBigEndian(dy)
        data.appendBigEndian(scrollX)
        data.appendBigEndian(scrollY)
        return data
    }

    public static func decode(from data: Data) throws -> MouseEventPayload {
        guard data.count >= MouseEventPayload.size else { throw ProtocolError.bufferTooShort }
        return MouseEventPayload(
            action: data[data.startIndex],
            button: data[data.startIndex + 1],
            dx: data.readBigEndianInt16(at: 2),
            dy: data.readBigEndianInt16(at: 4),
            scrollX: data.readBigEndianInt16(at: 6),
            scrollY: data.readBigEndianInt16(at: 8)
        )
    }
}

public struct KeyEventPayload: Equatable, Sendable {
    public static let size = 4

    public var action: UInt8
    public var modifiers: UInt8
    public var keyCode: UInt16

    public init(action: UInt8, modifiers: UInt8, keyCode: UInt16) {
        self.action = action
        self.modifiers = modifiers
        self.keyCode = keyCode
    }

    public func encoded() -> Data {
        var data = Data(capacity: KeyEventPayload.size)
        data.append(action)
        data.append(modifiers)
        data.appendBigEndian(keyCode)
        return data
    }

    public static func decode(from data: Data) throws -> KeyEventPayload {
        guard data.count >= KeyEventPayload.size else { throw ProtocolError.bufferTooShort }
        return KeyEventPayload(
            action: data[data.startIndex],
            modifiers: data[data.startIndex + 1],
            keyCode: data.readBigEndianUInt16(at: 2)
        )
    }
}

public struct ClockSyncPong: Equatable, Sendable {
    public static let size = 24

    public var t1: UInt64
    public var t2: UInt64
    public var t3: UInt64

    public init(t1: UInt64, t2: UInt64, t3: UInt64) {
        self.t1 = t1
        self.t2 = t2
        self.t3 = t3
    }

    public func rttUs(t4: UInt64) -> Int64 {
        (Int64(bitPattern: t4) &- Int64(bitPattern: t1))
            &- (Int64(bitPattern: t3) &- Int64(bitPattern: t2))
    }

    public func offsetUs(t4: UInt64) -> Int64 {
        ((Int64(bitPattern: t2) &- Int64(bitPattern: t1))
            &+ (Int64(bitPattern: t3) &- Int64(bitPattern: t4))) / 2
    }

    public func encoded() -> Data {
        var data = Data(capacity: ClockSyncPong.size)
        data.appendBigEndian(t1)
        data.appendBigEndian(t2)
        data.appendBigEndian(t3)
        return data
    }

    public static func decode(from data: Data) throws -> ClockSyncPong {
        guard data.count >= ClockSyncPong.size else { throw ProtocolError.bufferTooShort }
        return ClockSyncPong(
            t1: data.readBigEndianUInt64(at: 0),
            t2: data.readBigEndianUInt64(at: 8),
            t3: data.readBigEndianUInt64(at: 16)
        )
    }
}

/// 128-packet sliding replay window, identical logic to the Android
/// `ReplayGuard` and the Mac host `ReplayWindow`.
public final class ReplayGuard {
    private var maxSeq: UInt64 = 0
    private var low: UInt64 = 0
    private var high: UInt64 = 0
    private let lock = NSLock()

    public init() {}

    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        maxSeq = 0
        low = 0
        high = 0
    }

    public func accept(_ seq: UInt64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if seq == 0 { return false }
        if maxSeq == 0 {
            maxSeq = seq
            low = 1
            high = 0
            return true
        }
        if seq > maxSeq {
            let shift = seq - maxSeq
            if shift >= 128 {
                low = 1
                high = 0
            } else if shift >= 64 {
                let s = shift - 64
                high = s == 0 ? low : (low << s)
                low = 1
            } else {
                let s = shift
                high = (high << s) | (low >> (64 - s))
                low = (low << s) | 1
            }
            maxSeq = seq
            return true
        }
        let diff = maxSeq - seq
        if diff >= 128 { return false }
        if diff < 64 {
            let mask: UInt64 = 1 << diff
            if low & mask != 0 { return false }
            low |= mask
            return true
        }
        let mask: UInt64 = 1 << (diff - 64)
        if high & mask != 0 { return false }
        high |= mask
        return true
    }
}
