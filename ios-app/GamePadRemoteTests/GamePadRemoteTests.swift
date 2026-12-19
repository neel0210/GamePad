import CryptoKit
import XCTest
@testable import GamePadRemote

final class GamePadRemoteTests: XCTestCase {

    // MARK: - Protocol wire format (mirrors Android ProtocolTest)

    func testHeaderAndGamepadStateMatchesV2WireFormat() throws {
        let header = PacketHeader(
            channel: .input,
            msgType: InputMsg.gamepadState,
            flags: 0,
            sequence: 42,
            timestampUs: 100_000_000,
            payloadLen: GamepadState.size
        )
        let state = GamepadState(
            buttons: ButtonMask.a | ButtonMask.dpadRight,
            leftStickX: 0, leftStickY: 0, rightStickX: 0, rightStickY: 0
        )
        var wire = header.encoded()
        wire.append(state.encoded())
        let expected: [UInt8] = [
            0x50, 0x4B, 0x02, 0x02, 0x01, 0x00,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x2A,
            0x00, 0x00, 0x00, 0x00, 0x05, 0xF5, 0xE1, 0x00,
            0x00, 0x10,
            0x00, 0x00, 0x40, 0x01,
            0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
            0x00, 0x00,
            0x00, 0x00
        ]
        XCTAssertEqual([UInt8](wire), expected)
        XCTAssertEqual(try PacketHeader.decode(from: wire), header)
        XCTAssertEqual(
            try GamepadState.decode(from: wire.dropFirst(ProtocolConstants.headerSize)),
            state
        )
    }

    func testHeaderRejectsV1AndBadMagic() {
        var v1 = Data(repeating: 0, count: ProtocolConstants.headerSize)
        v1[0] = 0x50
        v1[1] = 0x4B
        v1[2] = 0x01
        v1[3] = 0x02
        v1[4] = 0x01
        XCTAssertThrowsError(try PacketHeader.decode(from: v1))

        var badMagic = Data(repeating: 0, count: ProtocolConstants.headerSize)
        badMagic[0] = 0x12
        badMagic[1] = 0x34
        badMagic[2] = 0x02
        badMagic[3] = 0x02
        XCTAssertThrowsError(try PacketHeader.decode(from: badMagic))
    }

    func testTouchMouseKeyRoundTrip() throws {
        let touch = TouchEventPayload(
            action: TouchEventPayload.actionDown, pointerId: 0, xNorm: 32768, yNorm: 16384
        )
        XCTAssertEqual(try TouchEventPayload.decode(from: touch.encoded()), touch)

        let mouse = MouseEventPayload(action: 0, button: 1, dx: -12, dy: 34, scrollX: 0, scrollY: -2)
        XCTAssertEqual(try MouseEventPayload.decode(from: mouse.encoded()), mouse)

        let key = KeyEventPayload(action: 0, modifiers: 0x08, keyCode: 0x24)
        XCTAssertEqual(try KeyEventPayload.decode(from: key.encoded()), key)
    }

    func testClockSyncPongComputesRttAndOffset() throws {
        let pong = ClockSyncPong(t1: 1_000, t2: 5_020, t3: 5_030)
        XCTAssertEqual(pong.rttUs(t4: 1_050), 40)
        XCTAssertEqual(pong.offsetUs(t4: 1_050), 4_000)
        XCTAssertEqual(try ClockSyncPong.decode(from: pong.encoded()), pong)
    }

    func testReplayGuard128Window() {
        let guardWindow = ReplayGuard()
        XCTAssertFalse(guardWindow.accept(0))
        XCTAssertTrue(guardWindow.accept(1))
        XCTAssertFalse(guardWindow.accept(1))
        XCTAssertTrue(guardWindow.accept(3))
        XCTAssertTrue(guardWindow.accept(2))
        XCTAssertFalse(guardWindow.accept(2))
        XCTAssertTrue(guardWindow.accept(130))
        XCTAssertFalse(guardWindow.accept(2)) // 130 - 2 = 128, outside window
        XCTAssertFalse(guardWindow.accept(3)) // already accepted, offset 127
        XCTAssertTrue(guardWindow.accept(4)) // unseen within window
        guardWindow.reset()
        XCTAssertTrue(guardWindow.accept(1))
    }

    // MARK: - Crypto (RFC 9382 Appendix B P-256 vector, same as Android)

    func testSpake2Rfc9382Vector() throws {
        let w = Data(hexString: "2ee57912099d31560b3a44b1184b9b4866e904c49d12ac5042c97dca461b1a5f")!
        let x = Data(hexString: "43dd0fd7215bdcb482879fca3220c6a968e66d70b1356cac18bb26c84a78d729")!
        let y = Data(hexString: "dcb60106f276b02606d8ef0a328c02e4b629f84f89786af5befb0bc75b6e66be")!
        let expectedPA = Data(hexString: "04a56fa807caaa53a4d28dbb9853b9815c61a411118a6fe516a8798434751470f9010153ac33d0d5f2047ffdb1a3e42c9b4e6be662766e1eeb4116988ede5f912c")!
        let expectedPB = Data(hexString: "0406557e482bd03097ad0cbaa5df82115460d951e3451962f1eaf4367a420676d09857ccbc522686c83d1852abfa8ed6e4a1155cf8f1543ceca528afb591a1e0b7")!
        let expectedKe = Data(hexString: "0e0672dc86f8e45565d338b0540abe69")!
        let expectedCA = Data(hexString: "58ad4aa88e0b60d5061eb6b5dd93e80d9c4f00d127c65b3b35b1b5281fee38f0")!
        let expectedCB = Data(hexString: "d3e2e547f1ae04f2dbdbf0fc4b79f8ecff2dff314b5d32fe9fcef2fb26dc459b")!

        let start = try CryptoEngine.spake2ClientStart(w: w, xOverride: x)
        XCTAssertEqual(start.pA, expectedPA)

        let idA = Data("server".utf8)
        let idB = Data("client".utf8)
        let host = try CryptoEngine.spake2HostRespond(
            w: w, pA: start.pA, yOverride: y,
            identityA: idA, identityB: idB, aad: Data()
        )
        XCTAssertEqual(host.pB, expectedPB)
        XCTAssertEqual(host.ke, expectedKe)
        XCTAssertEqual(host.expectedClientMac, expectedCA)
        XCTAssertEqual(host.hostMac, expectedCB)

        let client = try CryptoEngine.spake2ClientCompute(
            w: w, x: start.x, pA: start.pA, pB: host.pB,
            identityA: idA, identityB: idB, aad: Data()
        )
        XCTAssertEqual(client.ke, expectedKe)
        XCTAssertEqual(client.cA, expectedCA)
        XCTAssertEqual(client.expectedCB, expectedCB)
    }

    func testSpake2WrongPinFailsConfirmation() throws {
        let hostW = CryptoEngine.deriveSpake2W(
            secret: Data("482913".utf8), authMode: ProtocolConstants.authModePin
        )
        let badW = CryptoEngine.deriveSpake2W(
            secret: Data("000000".utf8), authMode: ProtocolConstants.authModePin
        )
        let start = try CryptoEngine.spake2ClientStart(w: badW)
        let host = try CryptoEngine.spake2HostRespond(w: hostW, pA: start.pA)
        let client = try CryptoEngine.spake2ClientCompute(
            w: badW, x: start.x, pA: start.pA, pB: host.pB
        )
        XCTAssertFalse(CryptoEngine.constantTimeEqual(client.cA, host.expectedClientMac))
    }

    func testDirectionalKeysDifferAndNonceFormat() throws {
        let root = Data(repeating: 0x42, count: 32)
        let clientNonce = Data(repeating: 1, count: 16)
        let hostNonce = Data(repeating: 2, count: 16)
        let keys = CryptoEngine.directionalKeyData(
            rootPsk: root, clientNonce: clientNonce, hostNonce: hostNonce
        )
        XCTAssertEqual(keys.c2h.count, 32)
        XCTAssertEqual(keys.h2c.count, 32)
        XCTAssertNotEqual(keys.c2h, keys.h2c)

        let nonce = try CryptoEngine.buildNonce(direction: .phoneToMac, sequence: 1)
        let nonceBytes = nonce.withUnsafeBytes { Data($0) }
        XCTAssertEqual(
            [UInt8](nonceBytes),
            [0x01, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1]
        )
    }

    func testChaChaPolyRoundTripAndTamperRejection() throws {
        let key = CryptoEngine.randomBytes(32)
        let nonce = try CryptoEngine.buildNonce(direction: .phoneToMac, sequence: 7)
        let aad = Data([0x50, 0x4B, 0x02, 0x02])
        let plaintext = Data("GamePad-v2-Input-Payload".utf8)
        let sealed = try CryptoEngine.encrypt(
            key: SymmetricKey(data: key), nonce: nonce, plaintext: plaintext, aad: aad
        )
        let opened = try CryptoEngine.decrypt(
            key: SymmetricKey(data: key), nonce: nonce, ciphertextWithTag: sealed, aad: aad
        )
        XCTAssertEqual(opened, plaintext)
        XCTAssertThrowsError(
            try CryptoEngine.decrypt(
                key: SymmetricKey(data: key), nonce: nonce,
                ciphertextWithTag: sealed, aad: Data([0x50, 0x4B, 0x02, 0x09])
            )
        )
    }

    // MARK: - Pairing payload parsing

    func testQrPairingParserAcceptsValidAndRejectsUnsafe() {
        let valid = QrPairingParser.parse(
            "gamepad://pair?v=2&name=Neel%20Mac&host=192.168.1.20&port=47890&secret=0123456789abcdef0123456789abcdef"
        )
        XCTAssertEqual(valid?.name, "Neel Mac")
        XCTAssertEqual(valid?.host, "192.168.1.20")
        XCTAssertEqual(valid?.port, 47890)
        XCTAssertEqual(valid?.secretHex, "0123456789abcdef0123456789abcdef")

        // Public IP, loopback, hostname, missing port, wrong version,
        // short secret, and leading-zero octet must all be rejected.
        let secret = "0123456789abcdef0123456789abcdef"
        XCTAssertNil(QrPairingParser.parse("gamepad://pair?v=2&host=8.8.8.8&port=47890&secret=\(secret)"))
        XCTAssertNil(QrPairingParser.parse("gamepad://pair?v=2&host=127.0.0.1&port=47890&secret=\(secret)"))
        XCTAssertNil(QrPairingParser.parse("gamepad://pair?v=2&host=example.com&port=47890&secret=\(secret)"))
        XCTAssertNil(QrPairingParser.parse("gamepad://pair?v=2&host=192.168.1.20&secret=\(secret)"))
        XCTAssertNil(QrPairingParser.parse("gamepad://pair?v=1&host=192.168.1.20&port=47890&secret=\(secret)"))
        XCTAssertNil(QrPairingParser.parse("gamepad://pair?v=2&host=192.168.1.20&port=47890&secret=abcd"))
        XCTAssertNil(QrPairingParser.parse("gamepad://pair?v=2&host=192.168.001.20&port=47890&secret=\(secret)"))
    }

    func testPrivateHostClassification() {
        XCTAssertTrue(QrPairingParser.isPrivateOrLinkLocalHost("10.0.0.5"))
        XCTAssertTrue(QrPairingParser.isPrivateOrLinkLocalHost("172.16.0.5"))
        XCTAssertTrue(QrPairingParser.isPrivateOrLinkLocalHost("172.31.255.1"))
        XCTAssertFalse(QrPairingParser.isPrivateOrLinkLocalHost("172.32.0.1"))
        XCTAssertTrue(QrPairingParser.isPrivateOrLinkLocalHost("192.168.0.1"))
        XCTAssertTrue(QrPairingParser.isPrivateOrLinkLocalHost("169.254.1.1"))
        XCTAssertFalse(QrPairingParser.isPrivateOrLinkLocalHost("192.169.0.1"))
    }

    // MARK: - Layouts and input math

    func testEveryLayoutHasCoreControls() {
        for type in ConsoleLayoutType.allCases {
            let ids = Set(ControllerLayoutEngine.defaultPlacements(type: type).map { $0.id })
            XCTAssertTrue(ids.contains(.dpad), "\(type) missing D-pad")
            XCTAssertTrue(ids.contains(.a), "\(type) missing A")
            XCTAssertTrue(ids.contains(.b), "\(type) missing B")
            XCTAssertTrue(ids.contains(.start), "\(type) missing Start")
            XCTAssertTrue(ids.contains(.select), "\(type) missing Select")
            if type.isDualStick {
                XCTAssertTrue(ids.contains(.leftStick), "\(type) missing left stick")
                XCTAssertTrue(ids.contains(.rightStick), "\(type) missing right stick")
                XCTAssertTrue(ids.contains(.zl), "\(type) missing ZL")
                XCTAssertTrue(ids.contains(.zr), "\(type) missing ZR")
            }
        }
        let ndsIds = Set(ControllerLayoutEngine.defaultPlacements(type: .nds).map { $0.id })
        XCTAssertTrue(ndsIds.contains(.ndsTouch))
    }

    func testDpadMaskDirectionsAndDiagonals() {
        XCTAssertEqual(ControllerLayoutEngine.resolveDpadMask(dx: 0, dy: 0), 0)
        XCTAssertEqual(
            ControllerLayoutEngine.resolveDpadMask(dx: 1, dy: 0),
            ButtonMask.dpadRight
        )
        XCTAssertEqual(
            ControllerLayoutEngine.resolveDpadMask(dx: 0, dy: -1),
            ButtonMask.dpadUp
        )
        XCTAssertEqual(
            ControllerLayoutEngine.resolveDpadMask(dx: 0.7, dy: 0.7),
            ButtonMask.dpadRight | ButtonMask.dpadDown
        )
        XCTAssertEqual(
            ControllerLayoutEngine.resolveDpadMask(dx: -0.7, dy: -0.7),
            ButtonMask.dpadLeft | ButtonMask.dpadUp
        )
    }

    func testRadialDeadZone() {
        let centered = ControllerLayoutEngine.applyRadialDeadZone(x: 0.05, y: 0, deadZone: 0.1)
        XCTAssertEqual(centered.x, 0)
        XCTAssertEqual(centered.y, 0)
        let full = ControllerLayoutEngine.applyRadialDeadZone(x: 1, y: 0, deadZone: 0.1)
        XCTAssertEqual(full.x, 32767)
        XCTAssertEqual(full.y, 0)
    }

    func testResponsiveScaleNeverCollapses() {
        // Small iPhone landscape, iPad split view, iPad full screen.
        XCTAssertGreaterThanOrEqual(
            ControllerLayoutEngine.responsiveControlScale(width: 667, layoutHeight: 311),
            0.55
        )
        XCTAssertGreaterThan(
            ControllerLayoutEngine.responsiveControlScale(width: 1180, layoutHeight: 820),
            ControllerLayoutEngine.responsiveControlScale(width: 667, layoutHeight: 311)
        )
    }

    func testGameProfileDetection() {
        XCTAssertEqual(
            GameProfileCatalog.detect(forGameTitle: "Pokemon Scarlet")?.id,
            "gen9_sv"
        )
        XCTAssertEqual(
            GameProfileCatalog.detect(forGameTitle: "Legends Arceus")?.id,
            "gen8_pla"
        )
        XCTAssertNil(GameProfileCatalog.detect(forGameTitle: "Tetris"))
    }

    func testVersionComparison() {
        XCTAssertEqual(AppModel.compareVersions("0.03", "0.03"), 0)
        XCTAssertEqual(AppModel.compareVersions("0.02", "0.03"), -1)
        XCTAssertEqual(AppModel.compareVersions("v0.10", "0.9"), 1)
        XCTAssertNil(AppModel.compareVersions("dev", "0.03"))
    }
}
