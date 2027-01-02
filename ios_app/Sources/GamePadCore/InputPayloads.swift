import Foundation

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
}

public struct MouseEventPayload: Equatable, Sendable {
    public static let size = 10

    public let action: UInt8
    public let button: UInt8
    public let dx: Int16
    public let dy: Int16
    public let scrollX: Int16
    public let scrollY: Int16

    public init(
        action: UInt8 = 0,
        button: UInt8 = 0,
        dx: Int16 = 0,
        dy: Int16 = 0,
        scrollX: Int16 = 0,
        scrollY: Int16 = 0
    ) {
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
