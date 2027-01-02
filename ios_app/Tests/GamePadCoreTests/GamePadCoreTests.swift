import CryptoKit
import XCTest
@testable import GamePadCore

final class GamePadCoreTests: XCTestCase {
    private let testPubKeyHex =
        "2152f8d19b791d24453242e15f2eab6cb7cffa7b6a5ed30097960e069881db12"
    private let testLifetimeKey =
        "GPP1-047H2-8HK8H-APC03-40004-QDRKV-ZR5WS-CFKC2-Y9VGC-83E62-F38EN-N3AS0-MCTR0-HTRA6-GEW0V-KER0A-4BZGM-Y760B-C3JM6-HVTH2-J0RVC-WFETY-N6WJZ-FB3XW-P7YAA-0WWWG"

    func testPacketHeaderRoundTripAndRejectsV1() throws {
        let hdr = PacketHeader(
            channel: .input,
            msgType: InputMsg.gamepadState,
            flags: ProtocolConstants.flagEncrypted,
            sequence: 42,
            timestampUs: 987654321,
            payloadLen: 16
        )
        let encoded = hdr.encode()
        XCTAssertEqual(encoded.count, ProtocolConstants.headerSize)
        XCTAssertEqual(try PacketHeader.decode(from: encoded), hdr)

        var badVersion = encoded
        badVersion[2] = 0x01
        XCTAssertThrowsError(try PacketHeader.decode(from: badVersion))
    }

    func testGamepadStateRoundTrip() throws {
        let state = GamepadState(
            buttons: ButtonMask.a | ButtonMask.zl | ButtonMask.dpadUp,
            leftStickX: -12345,
            leftStickY: 32767,
            rightStickX: 4000,
            rightStickY: -32768,
            leftTrigger: 200,
            rightTrigger: 15,
            specialFlags: 0
        )
        let encoded = state.encode()
        XCTAssertEqual(encoded.count, GamepadState.size)
        XCTAssertEqual(try GamepadState.decode(from: encoded), state)
    }

    func testReplayWindow() {
        var win = ReplayWindow()
        XCTAssertFalse(win.checkAndAccept(0))
        XCTAssertTrue(win.checkAndAccept(1))
        XCTAssertFalse(win.checkAndAccept(1))
        XCTAssertTrue(win.checkAndAccept(5))
        XCTAssertTrue(win.checkAndAccept(3))
        XCTAssertFalse(win.checkAndAccept(3))
        XCTAssertTrue(win.checkAndAccept(200))
        XCTAssertFalse(win.checkAndAccept(5))
    }

    func testSpake2P256AndDirectionalKeysRoundTrip() throws {
        let secret = Data("123456".utf8)
        let w = CryptoEngine.deriveSpake2W(secret: secret, authMode: ProtocolConstants.authModePin)
        let (x, pA) = try CryptoEngine.spake2ClientStart(w: w)
        let hostOut = try CryptoEngine.spake2HostRespond(w: w, pA: pA)
        let clientOut = try CryptoEngine.spake2ClientCompute(w: w, x: x, pA: pA, pB: hostOut.pB)

        XCTAssertEqual(clientOut.ke, hostOut.ke)
        XCTAssertTrue(CryptoEngine.constantTimeEqual(clientOut.cA, hostOut.expectedClientMac))
        XCTAssertTrue(CryptoEngine.constantTimeEqual(clientOut.expectedCB, hostOut.hostMac))

        let cNonce = CryptoEngine.randomBytes(16)
        let hNonce = CryptoEngine.randomBytes(16)
        let devId = CryptoEngine.randomBytes(16)
        let psk = CryptoEngine.deriveRootPsk(ke: clientOut.ke, clientNonce: cNonce, hostNonce: hNonce, deviceId: devId)
        let keys = CryptoEngine.deriveDirectionalKeys(rootPsk: psk, clientNonce: cNonce, hostNonce: hNonce)

        let aad = PacketHeader(channel: .input, msgType: InputMsg.gamepadState, flags: 1, sequence: 1, timestampUs: 100, payloadLen: 16).encode()
        let pt = GamepadState(buttons: ButtonMask.a).encode()
        let nonce = try CryptoEngine.buildNonce(direction: .phoneToHost, sequence: 1)
        let ct = try CryptoEngine.encrypt(key: keys.kC2H, nonce: nonce, plaintext: pt, aad: aad)
        let opened = try CryptoEngine.decrypt(key: keys.kC2H, nonce: nonce, ciphertextWithTag: ct, aad: aad)
        XCTAssertEqual(opened, pt)

        XCTAssertThrowsError(try CryptoEngine.decrypt(key: keys.kH2C, nonce: nonce, ciphertextWithTag: ct, aad: aad))
    }

    func testQrPairingParser() {
        let valid = "gamepad://pair?v=2&name=GamingPC&host=192.168.1.25&port=47890&secret=00112233445566778899aabbccddeeff"
        let parsed = QrPairingPayload.parse(valid)
        XCTAssertEqual(parsed?.name, "GamingPC")
        XCTAssertEqual(parsed?.host, "192.168.1.25")
        XCTAssertEqual(parsed?.port, 47890)
        XCTAssertEqual(parsed?.secretBytes()?.count, 16)

        XCTAssertNil(QrPairingPayload.parse("gamepad://pair?v=1&host=1.2.3.4&secret=00112233445566778899aabbccddeeff"))
        XCTAssertNil(QrPairingPayload.parse("gamepad://pair?v=2&host=1.2.3.4&secret=short"))
    }

    func testLayoutDpadAndDeadZone() {
        XCTAssertEqual(ControllerLayoutEngine.resolveDpadMask(dx: 0.0, dy: -1.0), ButtonMask.dpadUp)
        XCTAssertEqual(ControllerLayoutEngine.resolveDpadMask(dx: 1.0, dy: 0.0), ButtonMask.dpadRight)
        XCTAssertEqual(ControllerLayoutEngine.resolveDpadMask(dx: 0.7, dy: 0.7), ButtonMask.dpadRight | ButtonMask.dpadDown)
        XCTAssertEqual(ControllerLayoutEngine.resolveDpadMask(dx: 0.05, dy: 0.05), 0)
        XCTAssertEqual(ControllerLayoutEngine.applyDeadZone(0.10, deadZone: 0.15), 0.0)
        XCTAssertEqual(ControllerLayoutEngine.applyDeadZone(1.0, deadZone: 0.15), 1.0, accuracy: 0.001)
    }

    func testErgonomicPlacementsForPhoneAndPad() {
        for layout in ConsoleLayoutType.allCases {
            for (isPad, isPortrait) in [(false, false), (false, true), (true, false), (true, true)] {
                let placements = ControllerLayoutEngine.defaultPlacements(
                    for: layout,
                    isPad: isPad,
                    isPortrait: isPortrait
                )
                XCTAssertFalse(placements.isEmpty)
                let ids = Set(placements.map(\.id))
                XCTAssertEqual(ids.count, placements.count, "Duplicate control IDs in \(layout)")
                for p in placements {
                    XCTAssertTrue((0.05...0.95).contains(p.xNorm), "xNorm out of bounds for \(p.id)")
                    XCTAssertTrue((0.15...0.95).contains(p.yNorm), "yNorm out of bounds for \(p.id)")
                }

                // Verify mirror symmetry for paired controls
                let byId = Dictionary(uniqueKeysWithValues: placements.map { ($0.id, $0) })
                for (left, right) in [(ControlElementId.l, ControlElementId.r), (.zl, .zr), (.l3, .r3), (.select, .start), (.saveState, .loadState)] {
                    if let l = byId[left], let r = byId[right] {
                        XCTAssertEqual(l.xNorm + r.xNorm, 1.0, accuracy: 0.002, "Asymmetric xNorm for \(left)/\(right) in \(layout) pad=\(isPad) port=\(isPortrait)")
                        XCTAssertEqual(l.yNorm, r.yNorm, accuracy: 0.002, "Asymmetric yNorm for \(left)/\(right) in \(layout) pad=\(isPad) port=\(isPortrait)")
                    }
                }
            }
        }
    }

    func testNoOverlapAcrossViewportSizes() {
        func controlSize(_ id: ControlElementId, scale s: Double) -> (w: Double, h: Double) {
            switch id {
            case .dpad: return (114 * s, 114 * s)
            case .leftStick, .rightStick: return (86 * s, 86 * s)
            case .ndsTouch: return (196 * s, 142 * s)
            case .home, .l3, .r3, .fastForward, .saveState, .loadState: return (46 * s, 46 * s)
            case .start, .select: let b = 56 * s; return (b * 1.56, max(26, b * 0.62))
            case .l, .r, .zl, .zr: let b = 56 * s; return (b * 1.40, max(26, b * 0.62))
            default: return (56 * s, 56 * s)
            }
        }
        func isCircle(_ id: ControlElementId) -> Bool {
            switch id {
            case .start, .select, .l, .r, .zl, .zr, .ndsTouch: return false
            default: return true
            }
        }
        func viewportScale(w: Double, h: Double, isPad: Bool) -> Double {
            let shortSide = min(w, h)
            let wf = w / 720.0
            let hf = shortSide / 390.0
            if isPad {
                let raw = min(wf, hf)
                return min(1.24, max(0.78, 0.92 + (raw - 0.85) * 0.36))
            }
            return min(1.06, max(0.78, min(wf * 1.05, hf)))
        }
        func edgeGap(
            _ a: (id: ControlElementId, cx: Double, cy: Double, hw: Double, hh: Double),
            _ b: (id: ControlElementId, cx: Double, cy: Double, hw: Double, hh: Double)
        ) -> Double {
            let ac = isCircle(a.id), bc = isCircle(b.id)
            if ac && bc { return hypot(a.cx - b.cx, a.cy - b.cy) - (a.hw + b.hw) }
            if ac && !bc {
                let dx = max(0.0, abs(a.cx - b.cx) - b.hw)
                let dy = max(0.0, abs(a.cy - b.cy) - b.hh)
                return hypot(dx, dy) - a.hw
            }
            if !ac && bc { return edgeGap(b, a) }
            return max(abs(a.cx - b.cx) - (a.hw + b.hw), abs(a.cy - b.cy) - (a.hh + b.hh))
        }

        let cases: [(isPad: Bool, isPort: Bool, w: Double, h: Double)] = [
            (false, false, 667, 375), (false, false, 724, 354), (false, false, 750, 369),
            (false, false, 814, 409), (false, false, 832, 419),
            (false, true, 375, 667), (false, true, 390, 790), (false, true, 430, 860),
            (true, false, 1024, 744), (true, false, 1180, 800), (true, false, 1366, 1004),
            (true, true, 744, 1000), (true, true, 820, 1160), (true, true, 1024, 1346),
        ]
        for layout in ConsoleLayoutType.allCases {
            for c in cases {
                let vs = viewportScale(w: c.w, h: c.h, isPad: c.isPad)
                let edgePad = c.isPad ? 12.0 : 8.0
                let topClear = c.isPad ? 56.0 : 48.0
                let placements = ControllerLayoutEngine.defaultPlacements(for: layout, isPad: c.isPad, isPortrait: c.isPort)
                let rects = placements.map { p -> (id: ControlElementId, cx: Double, cy: Double, hw: Double, hh: Double) in
                    let dim = controlSize(p.id, scale: p.scale * vs)
                    let hw = dim.w / 2, hh = dim.h / 2
                    let minX = min(c.w / 2, hw + edgePad), maxX = max(minX, c.w - hw - edgePad)
                    let minY = min(c.h / 2, topClear + hh), maxY = max(minY, c.h - hh - edgePad)
                    let rx = p.xNorm * c.w, ry = p.yNorm * c.h
                    let cx = min(maxX, max(minX, rx)), cy = min(maxY, max(minY, ry))
                    XCTAssertEqual(cx, rx, accuracy: 0.5, "Clamped X \(p.id) on \(c.w)x\(c.h) \(layout)")
                    XCTAssertEqual(cy, ry, accuracy: 0.5, "Clamped Y \(p.id) on \(c.w)x\(c.h) \(layout)")
                    return (p.id, cx, cy, hw, hh)
                }
                for i in 0..<rects.count {
                    for j in (i + 1)..<rects.count {
                        let gap = edgeGap(rects[i], rects[j])
                        XCTAssertGreaterThanOrEqual(gap, 10.0, "Tight/overlap (\(rects[i].id),\(rects[j].id))=\(gap)pt on \(c.w)x\(c.h) \(layout)")
                    }
                }
            }
        }
    }

    func testAllAccentThemesPresentAndContrast() {
        XCTAssertEqual(RemoteThemeId.coreThemes.count, 4)
        XCTAssertEqual(RemoteThemeId.accentThemes.count, 10)
        XCTAssertEqual(ThemePaletteHex.contrastForeground(for: 0xFFD43B), 0x14141C)
        XCTAssertEqual(ThemePaletteHex.contrastForeground(for: 0x0E0F12), 0xFFFFFF)
    }

    func testShardedPubKeyAndDomainsReconstructCleanly() {
        let pub = LicenseVerifier.reconstructPubKey()
        XCTAssertEqual(pub.count, 32)
        let digest = Data(SHA256.hash(data: pub)).hexEncodedString()
        XCTAssertEqual(digest, "bab6188b8f082fbfdff28cc14ed53367eb23708887755c20829aacd496d4c889")
        XCTAssertEqual(LicenseVerifier.reconstructLicDomain().count, 19)
        XCTAssertEqual(LicenseVerifier.reconstructLeaseDomain().count, 21)
    }

    func testLicenseVerifierRejectsGarbageRevokedAndDesktopOnlyFlag() {
        guard case .invalid = LicenseVerifier.verify(keyStr: "NOT-A-KEY") else {
            return XCTFail("Expected invalid")
        }
        guard case .invalid = LicenseVerifier.verify(keyStr: "GPP1-AAAA") else {
            return XCTFail("Expected invalid")
        }
        // Revoked ID rejected
        if case .valid = LicenseVerifier.verify(
            keyStr: testLifetimeKey,
            nowDay: 200,
            pubKeyHex: testPubKeyHex,
            revokedIds: ["112233445566"]
        ) {
            XCTFail("Expected revoked key rejected")
        }
        // testLifetimeKey carries flags = 0x0F (no 0x10 bit); requiring only 0x10 rejects it
        if case .valid = LicenseVerifier.verify(
            keyStr: testLifetimeKey,
            nowDay: 200,
            pubKeyHex: testPubKeyHex,
            requiredFlags: LicenseVerifier.flagIOS
        ) {
            XCTFail("Expected missing dedicated flag rejected")
        }
    }

    func testLicenseVerifierCrockfordVectorAndUriExtraction() {
        guard case let .valid(payload, _) = LicenseVerifier.verify(
            keyStr: testLifetimeKey,
            nowDay: 200,
            pubKeyHex: testPubKeyHex
        ) else {
            return XCTFail("Expected valid Crockford GPP1 key")
        }
        XCTAssertEqual(payload.licenseIdHex, "112233445566")
        XCTAssertTrue(payload.isLifetime)
        XCTAssertTrue(payload.hasAccentThemes)

        let uri = "gpp://activate?server=https://attacker.invalid&key=\(testLifetimeKey)"
        XCTAssertEqual(LicenseVerifier.extractKey(from: uri), testLifetimeKey)
        guard case let .valid(uriPayload, _) = LicenseVerifier.verify(
            keyStr: uri,
            nowDay: 200,
            pubKeyHex: testPubKeyHex
        ) else {
            return XCTFail("Expected valid key extracted from gpp://activate URI")
        }
        XCTAssertEqual(uriPayload, payload)
    }

    func testEncryptedLicenseRetentionAndNoPlaintextLeak() throws {
        let suiteName = "com.gamepad.test.license.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("gamepad-core-test-\(UUID().uuidString)", isDirectory: true)
        let fileURL = tempDir.appendingPathComponent("license.key")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        KeychainStore.saveLicenseKey(testLifetimeKey, defaults: defaults, fileURL: fileURL, useKeychain: false)

        // Verify stored file is ChaChaPoly encrypted (GPENC2) and never contains raw GPP1 plaintext
        let rawBytes = try Data(contentsOf: fileURL)
        XCTAssertTrue(rawBytes.starts(with: Data("GPENC2".utf8)))
        XCTAssertNil(String(data: rawBytes, encoding: .utf8)?.range(of: "GPP1-"))
        XCTAssertNil(defaults.string(forKey: "com.gamepad.license.key.v1"))

        // Simulate file cleared while encrypted UserDefaults survived
        try FileManager.default.removeItem(at: fileURL)
        let restoredFromDefaults = KeychainStore.loadVerifiedLicense(
            nowDay: 200,
            pubKeyHex: testPubKeyHex,
            defaults: defaults,
            fileURL: fileURL,
            useKeychain: false
        )
        XCTAssertEqual(restoredFromDefaults?.payload.licenseIdHex, "112233445566")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))

        // Deactivate clears all layers
        KeychainStore.saveLicenseKey(nil, defaults: defaults, fileURL: fileURL, useKeychain: false)
        XCTAssertNil(
            KeychainStore.loadVerifiedLicense(
                nowDay: 200,
                pubKeyHex: testPubKeyHex,
                defaults: defaults,
                fileURL: fileURL,
                useKeychain: false
            )
        )
    }

    func testAppUpdateCheckerVersionAndReleaseSelection() {
        XCTAssertEqual(AppUpdateChecker.compareVersions("v1.0.1", "1.0.0"), 1)
        XCTAssertEqual(AppUpdateChecker.compareVersions("1.0", "1.0.0"), 0)
        XCTAssertEqual(AppUpdateChecker.compareVersions("0.9.9", "1.0.0"), -1)

        let releases: [[String: Any]] = [
            [
                "draft": true,
                "tag_name": "v9.0.0",
                "html_url": "https://github.com/neel0210/GamePad/releases/tag/v9.0.0",
                "body": "commit:9999999"
            ],
            [
                "draft": false,
                "tag_name": "v1.2.0",
                "html_url": "https://github.com/neel0210/GamePad/releases/tag/v1.2.0",
                "body": "Notes\ncommit:abcdef1234567",
                "assets": [
                    [
                        "name": "GamePad-iOS.ipa",
                        "browser_download_url": "https://github.com/neel0210/GamePad/releases/download/v1.2.0/GamePad-iOS.ipa"
                    ]
                ]
            ]
        ]

        let picked = AppUpdateChecker.pickAvailableUpdate(
            from: releases,
            localVersion: "1.0.0",
            localSha: "1111111"
        )
        XCTAssertEqual(picked?.version, "v1.2.0")
        XCTAssertEqual(picked?.ipaUrl?.lastPathComponent, "GamePad-iOS.ipa")

        let upToDate = AppUpdateChecker.pickAvailableUpdate(
            from: releases,
            localVersion: "1.2.0",
            localSha: "abcdef1"
        )
        XCTAssertNil(upToDate)

        // Dev build on same version must NOT prompt a false update
        let devSameVer = AppUpdateChecker.pickAvailableUpdate(
            from: releases,
            localVersion: "1.2.0",
            localSha: "dev"
        )
        XCTAssertNil(devSameVer)
    }

    // MARK: - Lease verification

    private func signedLease(
        body: String,
        key: Curve25519.Signing.PrivateKey
    ) throws -> (body: String, sigHex: String, pubKeyHex: String) {
        var msg = LicenseVerifier.reconstructLeaseDomain()
        msg.append(Data(body.utf8))
        let sig = try key.signature(for: msg)
        return (body, sig.hexEncodedString(), key.publicKey.rawRepresentation.hexEncodedString())
    }

    func testLeaseBearerValidClaimsAndRevocation() throws {
        let key = Curve25519.Signing.PrivateKey()
        let now: Int64 = 1_800_000_000
        let lease = try signedLease(
            body: "LEASE1|112233445566|ios-abcdef|active|\(now + 1800)|0f",
            key: key
        )
        let claims = LicenseVerifier.verifyLeaseBearer(
            leaseBody: lease.body,
            leaseSigHex: lease.sigHex,
            nowEpochSecs: now,
            pubKeyHex: lease.pubKeyHex
        )
        XCTAssertEqual(claims?.licenseIdHex, "112233445566")
        XCTAssertEqual(claims?.deviceId, "ios-abcdef")
        XCTAssertEqual(claims?.leasedUntilUnix, now + 1800)
        XCTAssertEqual(claims?.flags, 0x0f)

        // Revoked ID rejected in bearer lease
        XCTAssertNil(LicenseVerifier.verifyLeaseBearer(
            leaseBody: lease.body,
            leaseSigHex: lease.sigHex,
            nowEpochSecs: now,
            pubKeyHex: lease.pubKeyHex,
            revokedIds: ["112233445566"]
        ))

        // Exact boundary now == leasedUntil must be rejected (strict <)
        XCTAssertNil(LicenseVerifier.verifyLeaseBearer(
            leaseBody: lease.body,
            leaseSigHex: lease.sigHex,
            nowEpochSecs: now + 1800,
            pubKeyHex: lease.pubKeyHex
        ))

        XCTAssertTrue(LicenseVerifier.verifyLease(
            leaseBody: lease.body,
            leaseSigHex: lease.sigHex,
            expectedLicenseId: "112233445566",
            expectedDeviceId: "ios-abcdef",
            nowEpochSecs: now,
            pubKeyHex: lease.pubKeyHex
        ))
        XCTAssertFalse(LicenseVerifier.verifyLease(
            leaseBody: lease.body,
            leaseSigHex: lease.sigHex,
            expectedLicenseId: "112233445566",
            expectedDeviceId: "ios-other",
            nowEpochSecs: now,
            pubKeyHex: lease.pubKeyHex
        ))
    }

    func testLeaseBearerRejectsTamperedExpiredAndInactive() throws {
        let key = Curve25519.Signing.PrivateKey()
        let now: Int64 = 1_800_000_000

        let valid = try signedLease(
            body: "LEASE1|112233445566|ios-abcdef|active|\(now + 1800)|0f",
            key: key
        )
        XCTAssertNil(LicenseVerifier.verifyLeaseBearer(
            leaseBody: "LEASE1|112233445566|ios-abcdef|active|\(now + 999_999)|0f",
            leaseSigHex: valid.sigHex,
            nowEpochSecs: now,
            pubKeyHex: valid.pubKeyHex
        ))
        let other = try signedLease(body: valid.body, key: Curve25519.Signing.PrivateKey())
        XCTAssertNil(LicenseVerifier.verifyLeaseBearer(
            leaseBody: valid.body,
            leaseSigHex: other.sigHex,
            nowEpochSecs: now,
            pubKeyHex: valid.pubKeyHex
        ))

        let expired = try signedLease(
            body: "LEASE1|112233445566|ios-abcdef|active|\(now - 1)|0f",
            key: key
        )
        XCTAssertNil(LicenseVerifier.verifyLeaseBearer(
            leaseBody: expired.body,
            leaseSigHex: expired.sigHex,
            nowEpochSecs: now,
            pubKeyHex: expired.pubKeyHex
        ))

        let suspended = try signedLease(
            body: "LEASE1|112233445566|ios-abcdef|suspended|\(now + 1800)|0f",
            key: key
        )
        XCTAssertNil(LicenseVerifier.verifyLeaseBearer(
            leaseBody: suspended.body,
            leaseSigHex: suspended.sigHex,
            nowEpochSecs: now,
            pubKeyHex: suspended.pubKeyHex
        ))
    }
}
