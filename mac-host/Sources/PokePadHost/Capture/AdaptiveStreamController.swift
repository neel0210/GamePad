import Foundation

public final class AdaptiveStreamController {
    private let minBitrateBps = 2_000_000
    private let maxBitrateBps = 20_000_000

    public private(set) var currentBitrateBps: Int = 6_000_000
    public private(set) var currentFps: Int = 60
    private var lastInputTimestamp = Date()

    public init() {}

    public func noteUserInput() {
        lastInputTimestamp = Date()
        if currentFps != 60 {
            currentFps = 60
        }
    }

    /// Lowers FPS to 15 when idle > 10s to save Mac & phone battery.
    public func evaluateIdleFps(now: Date = Date()) -> Int {
        let idle = now.timeIntervalSince(lastInputTimestamp) > 10.0
        currentFps = idle ? 15 : 60
        return currentFps
    }

    public func adjustBitrate(packetLossPct: Float, rttMs: Float) -> Int {
        if packetLossPct >= 3.0 || rttMs >= 60.0 {
            currentBitrateBps = max(minBitrateBps, Int(Double(currentBitrateBps) * 0.65))
        } else if packetLossPct >= 1.0 || rttMs >= 35.0 {
            currentBitrateBps = max(minBitrateBps, Int(Double(currentBitrateBps) * 0.85))
        } else {
            currentBitrateBps = min(maxBitrateBps, currentBitrateBps + 500_000)
        }
        return currentBitrateBps
    }
}
