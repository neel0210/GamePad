import XCTest
@testable import PokePadHost

final class ProtocolTests: XCTestCase {
    func testHeaderAndGamepadStateMatchesSpecExample1() throws {
        let header = PacketHeader(
            channel: .input,
            msgType: InputMsg.gamepadState,
            flags: 0,
            sequence: 42,
            timestampUs: 100_000_000,
            payloadLen: UInt16(GamepadState.size)
        )
        let state = GamepadState(buttons: (1 << 0) | (1 << 14))

        var wire = header.encode()
        wire.append(state.encode())

        let expected: [UInt8] = [
            0x50, 0x4B, 0x01, 0x02, 0x01, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x2A,
            0x00, 0x00, 0x00, 0x00, 0x05, 0xF5, 0xE1, 0x00,
            0x00, 0x10,
            0x00, 0x00, 0x40, 0x01,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00,
            0x00, 0x00
        ]
        XCTAssertEqual([UInt8](wire), expected)

        let decodedHeader = try PacketHeader.decode(from: wire, offset: 0)
        let decodedState = try GamepadState.decode(from: wire, offset: ProtocolConstants.headerSize)
        XCTAssertEqual(decodedHeader, header)
        XCTAssertEqual(decodedState, state)
    }

    func testInvalidMagicThrows() {
        let bad = Data([0x12, 0x34] + Array(repeating: 0, count: 22))
        XCTAssertThrowsError(try PacketHeader.decode(from: bad)) { err in
            XCTAssertEqual(err as? ProtocolError, .invalidMagic(0x1234))
        }
    }

    func testControlDisconnectHeaderRoundTrip() throws {
        let hdr = PacketHeader(
            channel: .control,
            msgType: ControlMsg.disconnect,
            flags: ProtocolConstants.flagEncrypted,
            sequence: 900_000,
            timestampUs: 0,
            payloadLen: 0
        )
        let decoded = try PacketHeader.decode(from: hdr.encode(), offset: 0)
        XCTAssertEqual(decoded, hdr)
    }

    func testAppUpdaterExtractCommitSha() {
        XCTAssertEqual(
            AppUpdater.extractCommitSha(from: "Installer notes\n  COMMIT:abcdef1234567  \n"),
            "abcdef1234567"
        )
        XCTAssertEqual(AppUpdater.extractCommitSha(from: "No sha present"), "")
    }
}
