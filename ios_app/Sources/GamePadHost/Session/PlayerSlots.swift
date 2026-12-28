#if os(macOS)
import Foundation

/// Phase 4 multi-controller foundation (macOS): pure player-slot
/// allocation shared by the advertiser (session map) and the UI
/// (connected-device list). Mirrors host-rs `sessions.rs`.
///
/// macOS limitation, stated plainly: there is no user-space virtual
/// gamepad API on macOS (that requires a signed DriverKit extension),
/// so each player routes through their own keymap profile to CGEvent
/// keyboard injection. Virtual Xbox pads exist only on the Windows
/// host via ViGEmBus. See docs/MULTIPLAYER.md.
public enum PlayerSlots {
    /// Single-player cap on the Free tier (P1 only).
    public static let freeMaxPlayers = 1

    /// Hard cap on simultaneous phones with GamePad Pro (P1...P4).
    public static let maxPlayers = 4

    /// Effective player cap for the current license tier (Free: P1, Pro: P1-P4).
    public static func maxPlayers(isPro: Bool) -> Int {
        isPro ? maxPlayers : freeMaxPlayers
    }

    /// PAIR_RESULT status sent when host is at its current player cap
    /// (0 ok, 1 bad code, 2 unknown device, 3 pairing closed, 4 rate limited, 5 full).
    public static let pairStatusHostFull: UInt8 = 5

    /// Lowest free player slot in 1...cap, or nil when full.
    public static func lowestFreeSlot(occupied: [Int], maxPlayers cap: Int = PlayerSlots.maxPlayers) -> Int? {
        let clampedCap = max(freeMaxPlayers, min(PlayerSlots.maxPlayers, cap))
        return (1...clampedCap).first { !occupied.contains($0) }
    }

    /// Slot a (re)connecting device should get: its existing slot when
    /// it already has a session (re-auth never moves or evicts anyone),
    /// otherwise the lowest free slot within `cap`, otherwise nil (host full).
    public static func slotForConnect(
        existingSlot: Int?,
        occupied: [Int],
        maxPlayers cap: Int = PlayerSlots.maxPlayers
    ) -> Int? {
        let clampedCap = max(freeMaxPlayers, min(PlayerSlots.maxPlayers, cap))
        if let existingSlot, (1...clampedCap).contains(existingSlot) {
            return existingSlot
        }
        return lowestFreeSlot(occupied: occupied, maxPlayers: clampedCap)
    }
}

public enum SessionTransport: String, Sendable {
    case udp = "Wi-Fi/UDP"
    case tcpUsb = "USB/TCP"
}

/// One connected phone as shown on the pairing screen.
public struct ConnectedDeviceInfo: Identifiable, Equatable, Sendable {
    public let deviceId: String
    public var name: String
    public var slot: Int
    public var peerIp: String
    public var transport: SessionTransport
    public var emulator: EmulatorId
    public var lastPacketAt: Date

    public var id: String { deviceId }

    public init(
        deviceId: String,
        name: String,
        slot: Int,
        peerIp: String,
        transport: SessionTransport = .udp,
        emulator: EmulatorId,
        lastPacketAt: Date = Date()
    ) {
        self.deviceId = deviceId
        self.name = name
        self.slot = slot
        self.peerIp = peerIp
        self.transport = transport
        self.emulator = emulator
        self.lastPacketAt = lastPacketAt
    }
}
#endif
