#if os(macOS)
import XCTest
@testable import GamePadHost

final class PlayerSlotsTests: XCTestCase {
    func testLowestFreeSlotAllocatesAndCapsAtFour() {
        XCTAssertEqual(PlayerSlots.lowestFreeSlot(occupied: []), 1)
        XCTAssertEqual(PlayerSlots.lowestFreeSlot(occupied: [1]), 2)
        XCTAssertEqual(PlayerSlots.lowestFreeSlot(occupied: [1, 3]), 2) // gap refilled
        XCTAssertEqual(PlayerSlots.lowestFreeSlot(occupied: [2, 3, 4]), 1)
        XCTAssertNil(PlayerSlots.lowestFreeSlot(occupied: [1, 2, 3, 4])) // 5th rejected
        XCTAssertEqual(PlayerSlots.lowestFreeSlot(occupied: [1, 1, 9, 0]), 2)
    }

    func testReconnectKeepsSlotEvenWhenFull() {
        XCTAssertEqual(
            PlayerSlots.slotForConnect(existingSlot: 3, occupied: [1, 2, 3, 4]),
            3
        )
        XCTAssertNil(PlayerSlots.slotForConnect(existingSlot: nil, occupied: [1, 2, 3, 4]))
        XCTAssertEqual(PlayerSlots.slotForConnect(existingSlot: nil, occupied: [1, 3, 4]), 2)
        XCTAssertEqual(PlayerSlots.slotForConnect(existingSlot: 9, occupied: [1]), 2)
    }

    func testConnectedDeviceInfoIdentityIsDeviceId() {
        let info = ConnectedDeviceInfo(
            deviceId: "abc",
            name: "Pixel",
            slot: 2,
            peerIp: "10.0.0.5",
            emulator: .ryujinx
        )
        XCTAssertEqual(info.id, "abc")
        XCTAssertEqual(info.transport, .udp)
    }

    func testFreeTierCapsAtP1AndProUnlocksP1ToP4() {
        XCTAssertEqual(PlayerSlots.freeMaxPlayers, 1)
        XCTAssertEqual(PlayerSlots.maxPlayers(isPro: false), 1)
        XCTAssertEqual(PlayerSlots.maxPlayers(isPro: true), 4)

        // Free tier allows P1 and rejects P2+
        XCTAssertEqual(PlayerSlots.lowestFreeSlot(occupied: [], maxPlayers: 1), 1)
        XCTAssertNil(PlayerSlots.lowestFreeSlot(occupied: [1], maxPlayers: 1))
        XCTAssertNil(PlayerSlots.slotForConnect(existingSlot: nil, occupied: [1], maxPlayers: 1))
        // P1 reconnect stays on P1 even under Free cap
        XCTAssertEqual(PlayerSlots.slotForConnect(existingSlot: 1, occupied: [1], maxPlayers: 1), 1)

        // Pro tier unlocks P2-P4
        XCTAssertEqual(PlayerSlots.slotForConnect(existingSlot: nil, occupied: [1], maxPlayers: 4), 2)
        XCTAssertEqual(PlayerSlots.slotForConnect(existingSlot: nil, occupied: [1, 2, 3], maxPlayers: 4), 4)
        XCTAssertNil(PlayerSlots.slotForConnect(existingSlot: nil, occupied: [1, 2, 3, 4], maxPlayers: 4))
    }
}
#endif
