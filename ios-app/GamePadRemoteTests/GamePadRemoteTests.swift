import XCTest
@testable import GamePadRemote

final class GamePadRemoteTests: XCTestCase {
    func testPacketHeaderRoundTripAndVersionReject() throws {
        let hdr = PacketHeader(
            channel: .input,
            msgType: InputMsg.gamepadState,
            flags: ProtocolConstants.flagEncrypted,
            sequence: 42,
            timestampUs: 123_456_789,
            payloadLen: 16
        )
        let enc = hdr.encode()
        XCTAssertEqual(enc.count, ProtocolConstants.headerSize)
        XCTAssertEqual(try PacketHeader.decode(from: enc), hdr)

        var badVer = enc
        badVer[2] = 0x01
        XCTAssertThrowsError(try PacketHeader.decode(from: badVer)) { err in
            XCTAssertEqual(err as? ProtocolError, .unsupportedVersion(0x01))
        }

        var badMagic = enc
        badMagic[0] = 0x00
        XCTAssertThrowsError(try PacketHeader.decode(from: badMagic))
    }

    func testGamepadStateAndTouchRoundTrip() throws {
        let state = GamepadState(
            buttons: ButtonMask.a | ButtonMask.dpadUp | ButtonMask.zr,
            leftStickX: -16000,
            leftStickY: 32000,
            rightStickX: 1234,
            rightStickY: -5678,
            leftTrigger: 200,
            rightTrigger: 15,
            specialFlags: 3
        )
        let decoded = try GamepadState.decode(from: state.encode())
        XCTAssertEqual(decoded, state)

        let touch = TouchEventPayload(action: TouchEventPayload.actionMove, pointerId: 2, xNorm: 32768, yNorm: 65535)
        XCTAssertEqual(try TouchEventPayload.decode(from: touch.encode()), touch)

        let pong = ClockSyncPong(t1: 1000, t2: 1200, t3: 1300)
        XCTAssertEqual(try ClockSyncPong.decode(from: pong.encode()), pong)
        XCTAssertEqual(pong.computeRttUs(t4: 1800), 700)
    }

    func testReplayWindowSlidingSemantics() {
        var win = ReplayWindow()
        XCTAssertFalse(win.checkAndAccept(0))
        XCTAssertTrue(win.checkAndAccept(1))
        XCTAssertFalse(win.checkAndAccept(1))
        XCTAssertTrue(win.checkAndAccept(5))
        XCTAssertTrue(win.checkAndAccept(3))
        XCTAssertFalse(win.checkAndAccept(3))
        XCTAssertTrue(win.checkAndAccept(200))
        XCTAssertFalse(win.checkAndAccept(50)) // stale (>= 128 behind)
        XCTAssertTrue(win.checkAndAccept(199))
    }

    func testSpake2RoundTripAndWrongPinRejected() throws {
        let pin = Data("482913".utf8)
        let wClient = CryptoEngine.deriveSpake2W(secret: pin, authMode: ProtocolConstants.authModePin)
        let wHost = CryptoEngine.deriveSpake2W(secret: pin, authMode: ProtocolConstants.authModePin)
        let start = try CryptoEngine.spake2ClientStart(w: wClient)
        let hostOut = try CryptoEngine.spake2HostRespond(w: wHost, pA: start.pA)
        let clientOut = try CryptoEngine.spake2ClientCompute(w: wClient, x: start.x, pA: start.pA, pB: hostOut.pB)

        XCTAssertTrue(CryptoEngine.constantTimeEqual(clientOut.ke, hostOut.ke))
        XCTAssertTrue(CryptoEngine.constantTimeEqual(clientOut.clientMac, hostOut.expectedClientMac))
        XCTAssertTrue(CryptoEngine.constantTimeEqual(clientOut.expectedHostMac, hostOut.hostMac))

        // Wrong PIN must not match confirmation MAC
        let wWrong = CryptoEngine.deriveSpake2W(secret: Data("000000".utf8), authMode: ProtocolConstants.authModePin)
        let hostWrong = try CryptoEngine.spake2HostRespond(w: wWrong, pA: start.pA)
        XCTAssertFalse(CryptoEngine.constantTimeEqual(clientOut.clientMac, hostWrong.expectedClientMac))

        // QR secret mode (0x01) + directional ChaCha20-Poly1305
        let qrSecret = CryptoEngine.randomBytes(16)
        let wQr = CryptoEngine.deriveSpake2W(secret: qrSecret, authMode: ProtocolConstants.authModeQrSecret)
        let qStart = try CryptoEngine.spake2ClientStart(w: wQr)
        let qHost = try CryptoEngine.spake2HostRespond(w: wQr, pA: qStart.pA)
        let qClient = try CryptoEngine.spake2ClientCompute(w: wQr, x: qStart.x, pA: qStart.pA, pB: qHost.pB)
        XCTAssertTrue(CryptoEngine.constantTimeEqual(qClient.ke, qHost.ke))

        let cNonce = CryptoEngine.randomBytes(16)
        let hNonce = CryptoEngine.randomBytes(16)
        let devId = CryptoEngine.randomBytes(16)
        let root = CryptoEngine.deriveRootPsk(ke: qClient.ke, clientNonce: cNonce, hostNonce: hNonce, deviceId: devId)
        let (kC2H, kH2C) = CryptoEngine.deriveDirectionalKeys(rootPsk: root, clientNonce: cNonce, hostNonce: hNonce)

        let aad = PacketHeader(channel: .input, msgType: InputMsg.gamepadState, flags: ProtocolConstants.flagEncrypted, sequence: 7, timestampUs: 99, payloadLen: 16).encode()
        let pt = GamepadState(buttons: ButtonMask.a).encode()
        let n1 = try CryptoEngine.buildNonce(direction: .phoneToHost, sequence: 7)
        let ct = try CryptoEngine.encrypt(key: kC2H, nonce: n1, plaintext: pt, aad: aad)
        XCTAssertEqual(try CryptoEngine.decrypt(key: kC2H, nonce: n1, ciphertextWithTag: ct, aad: aad), pt)

        // Wrong key (reverse direction) must fail
        XCTAssertThrowsError(try CryptoEngine.decrypt(key: kH2C, nonce: n1, ciphertextWithTag: ct, aad: aad))
    }

    func testQrPairingParserValidation() {
        let valid = "gamepad://pair?v=2&name=Neel%20Mac&host=192.168.1.50&port=47890&secret=00112233445566778899aabbccddeeff"
        let parsed = QrPairingParser.parse(valid)
        XCTAssertEqual(parsed?.name, "Neel Mac")
        XCTAssertEqual(parsed?.host, "192.168.1.50")
        XCTAssertEqual(parsed?.port, 47890)
        XCTAssertEqual(parsed?.secretHex, "00112233445566778899aabbccddeeff")

        // Reject v1, loopback, public IP, hostname, short secret, invalid port
        XCTAssertNil(QrPairingParser.parse(valid.replacingOccurrences(of: "v=2", with: "v=1")))
        XCTAssertNil(QrPairingParser.parse(valid.replacingOccurrences(of: "192.168.1.50", with: "127.0.0.1")))
        XCTAssertNil(QrPairingParser.parse(valid.replacingOccurrences(of: "192.168.1.50", with: "8.8.8.8")))
        XCTAssertNil(QrPairingParser.parse(valid.replacingOccurrences(of: "192.168.1.50", with: "evil.example.com")))
        XCTAssertNil(QrPairingParser.parse(valid.replacingOccurrences(of: "00112233445566778899aabbccddeeff", with: "deadbeef")))
        XCTAssertNil(QrPairingParser.parse(valid.replacingOccurrences(of: "47890", with: "99999")))
        XCTAssertEqual(QrPairingParser.sanitizeName("Hi\u{202E}Mac\n"), "HiMac")
    }

    func testControllerLayoutEngine() {
        XCTAssertEqual(ControllerLayoutEngine.resolveDpadMask(dx: 0.9, dy: 0.0), ButtonMask.dpadRight)
        XCTAssertEqual(ControllerLayoutEngine.resolveDpadMask(dx: 0.7, dy: -0.7), ButtonMask.dpadRight | ButtonMask.dpadUp)
        XCTAssertEqual(ControllerLayoutEngine.resolveDpadMask(dx: 0.05, dy: 0.05), 0)

        let (zx, zy) = ControllerLayoutEngine.applyRadialDeadZone(x: 0.05, y: 0.05, deadZone: 0.15)
        XCTAssertEqual(zx, 0)
        XCTAssertEqual(zy, 0)

        let (fx, fy) = ControllerLayoutEngine.applyRadialDeadZone(x: 1.0, y: 0.0, deadZone: 0.15)
        XCTAssertEqual(fx, Int16.max)
        XCTAssertEqual(fy, 0)

        for console in ConsoleLayoutType.allCases {
            for isPad in [false, true] {
                let placements = ControllerLayoutEngine.defaultPlacements(for: console, isPad: isPad)
                XCTAssertFalse(placements.isEmpty)
                for p in placements {
                    XCTAssertTrue((0.05...0.95).contains(p.xNorm))
                    XCTAssertTrue((0.05...0.95).contains(p.yNorm))
                }
            }
        }
    }

    func testIPadAndIPhoneLayoutsZeroOverlapAndInBounds() {
        struct ScreenSpec {
            let name: String
            let width: CGFloat
            let height: CGFloat
            let portrait: Bool
            let isPad: Bool
            let topInset: CGFloat
        }
        let specs: [ScreenSpec] = [
            ScreenSpec(name: "iPadA16-Landscape", width: 1180, height: 820, portrait: false, isPad: true, topInset: 58),
            ScreenSpec(name: "iPadPro13-Landscape", width: 1376, height: 1032, portrait: false, isPad: true, topInset: 58),
            ScreenSpec(name: "iPadA16-Portrait", width: 820, height: 1180, portrait: true, isPad: true, topInset: 58),
            ScreenSpec(name: "iPhone14PM-Landscape", width: 932, height: 430, portrait: false, isPad: false, topInset: 58)
        ]

        for spec in specs {
            let lh = spec.height - spec.topInset
            let sizeScale = ControllerLayoutEngine.responsiveControlScale(
                widthPt: spec.width,
                layoutHeightPt: lh,
                isPad: spec.isPad
            )
            for console in ConsoleLayoutType.allCases {
                let placements = ControllerLayoutEngine.defaultPlacements(
                    for: console,
                    portrait: spec.portrait,
                    isPad: spec.isPad
                )
                let frames: [(ControlElementId, CGRect)] = placements.map { p in
                    let sz = ControllerLayoutEngine.controlSizePt(id: p.id, placementScale: p.scale, sizeScale: sizeScale)
                    let cx = p.xNorm * spec.width
                    let cy = spec.topInset + p.yNorm * lh
                    return (p.id, CGRect(x: cx - sz.width / 2, y: cy - sz.height / 2, width: sz.width, height: sz.height))
                }

                // Every control must stay strictly inside screen bounds below topInset
                for (id, rect) in frames {
                    XCTAssertGreaterThanOrEqual(rect.minX, 0, "\(spec.name) \(console) \(id) clipped left: \(rect)")
                    XCTAssertLessThanOrEqual(rect.maxX, spec.width, "\(spec.name) \(console) \(id) clipped right: \(rect)")
                    XCTAssertGreaterThanOrEqual(rect.minY, spec.topInset - 1, "\(spec.name) \(console) \(id) clipped top: \(rect)")
                    XCTAssertLessThanOrEqual(rect.maxY, spec.height, "\(spec.name) \(console) \(id) clipped bottom: \(rect)")
                }

                // No two controls may overlap
                for i in 0..<frames.count {
                    for j in (i + 1)..<frames.count {
                        let a = frames[i]
                        let b = frames[j]
                        XCTAssertFalse(
                            a.1.intersects(b.1),
                            "\(spec.name) \(console): \(a.0) \(a.1) overlaps \(b.0) \(b.1)"
                        )
                    }
                }
            }
        }
    }
}
