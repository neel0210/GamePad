#if os(macOS)
import XCTest
@testable import GamePadHost

final class ProtocolTests: XCTestCase {
    func testHeaderV2AndGamepadStateRoundTrip() throws {
        let header = PacketHeader(
            channel: .input,
            msgType: InputMsg.gamepadState,
            flags: ProtocolConstants.flagEncrypted,
            sequence: 42,
            timestampUs: 100_000_000,
            payloadLen: UInt16(GamepadState.size)
        )
        let state = GamepadState(buttons: (1 << 0) | (1 << 14))

        var wire = header.encode()
        wire.append(state.encode())

        let expected: [UInt8] = [
            0x50, 0x4B, 0x02, 0x02, 0x01, 0x01,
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

    func testV1Rejected() {
        var wire = PacketHeader(
            channel: .input,
            msgType: InputMsg.gamepadState,
            flags: 1,
            sequence: 1,
            timestampUs: 0,
            payloadLen: 16
        ).encode()
        wire[2] = 0x01
        XCTAssertThrowsError(try PacketHeader.decode(from: wire)) { err in
            XCTAssertEqual(err as? ProtocolError, .unsupportedVersion(0x01))
        }
    }

    func testInvalidMagicThrows() {
        let bad = Data([0x12, 0x34] + Array(repeating: 0, count: 22))
        XCTAssertThrowsError(try PacketHeader.decode(from: bad)) { err in
            XCTAssertEqual(err as? ProtocolError, .invalidMagic(0x1234))
        }
    }

    func testReplayWindow() {
        var win = ReplayWindow()
        XCTAssertFalse(win.checkAndAccept(0))
        XCTAssertTrue(win.checkAndAccept(1))
        XCTAssertFalse(win.checkAndAccept(1))
        XCTAssertTrue(win.checkAndAccept(10))
        XCTAssertTrue(win.checkAndAccept(5))
        XCTAssertFalse(win.checkAndAccept(5))
        XCTAssertTrue(win.checkAndAccept(200))
        XCTAssertFalse(win.checkAndAccept(5))
        XCTAssertTrue(win.checkAndAccept(100))
    }

    func testAppUpdaterExtractCommitShaAndVersionComparison() {
        XCTAssertEqual(
            AppUpdater.extractCommitSha(from: "Installer notes\n  COMMIT:abcdef1234567  \n"),
            "abcdef1234567"
        )
        XCTAssertEqual(AppUpdater.extractCommitSha(from: "No sha present"), "")
        XCTAssertTrue(AppUpdater.allowReleaseVersion("v0.11", localVersion: "0.10"))
        XCTAssertTrue(AppUpdater.allowReleaseVersion("v0.10", localVersion: "0.10"))
        XCTAssertFalse(AppUpdater.allowReleaseVersion("v0.9", localVersion: "0.10"))

        XCTAssertTrue(AppUpdater.shouldOfferInstallToApplications(bundleURL: URL(fileURLWithPath: "/Volumes/GamePad Host/GamePadHost.app")))
        XCTAssertTrue(AppUpdater.shouldOfferInstallToApplications(bundleURL: URL(fileURLWithPath: "/Users/test/Downloads/GamePadHost.app")))
        XCTAssertFalse(AppUpdater.shouldOfferInstallToApplications(bundleURL: URL(fileURLWithPath: "/Applications/GamePadHost.app")))
        XCTAssertFalse(AppUpdater.shouldOfferInstallToApplications(bundleURL: URL(fileURLWithPath: "/Users/test/project/DerivedData/Build/Products/Debug/GamePadHost.app")))
        XCTAssertTrue(AppUpdater.isInstalledBundle(URL(fileURLWithPath: "/Applications/GamePadHost.app")))
    }
}
#endif
