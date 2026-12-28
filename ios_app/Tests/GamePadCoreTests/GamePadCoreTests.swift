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

        // Wrong direction key must fail AEAD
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
            for (isPad, isPortrait) in [(false, false), (true, false), (true, true)] {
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
            }
        }
    }

    func testAllAccentThemesPresentAndContrast() {
        XCTAssertEqual(RemoteThemeId.coreThemes.count, 4)
        XCTAssertEqual(RemoteThemeId.accentThemes.count, 10)
        XCTAssertEqual(ThemePaletteHex.contrastForeground(for: 0xFFD43B), 0x14141C)
        XCTAssertEqual(ThemePaletteHex.contrastForeground(for: 0x0E0F12), 0xFFFFFF)
    }

    func testLicenseVerifierRejectsGarbage() {
        guard case .invalid = LicenseVerifier.verify(keyStr: "NOT-A-KEY") else {
            return XCTFail("Expected invalid")
        }
        guard case .invalid = LicenseVerifier.verify(keyStr: "GPP1-AAAA") else {
            return XCTFail("Expected invalid")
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

        let uri = "gpp://activate?server=https://example.test&key=\(testLifetimeKey)"
        guard case let .valid(uriPayload, _) = LicenseVerifier.verify(
            keyStr: uri,
            nowDay: 200,
            pubKeyHex: testPubKeyHex
        ) else {
            return XCTFail("Expected valid key extracted from gpp://activate URI")
        }
        XCTAssertEqual(uriPayload, payload)
    }

    func testLicenseRetentionAndSelfHealAcrossUpdate() throws {
        let suiteName = "com.gamepad.test.license.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("gamepad-core-test-\(UUID().uuidString)", isDirectory: true)
        let fileURL = tempDir.appendingPathComponent("license.key")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        KeychainStore.saveLicenseKey(testLifetimeKey, defaults: defaults, fileURL: fileURL, useKeychain: false)

        // Simulate file cleared during update while UserDefaults survived
        try FileManager.default.removeItem(at: fileURL)
        let restoredFromDefaults = KeychainStore.loadVerifiedLicense(
            nowDay: 200,
            pubKeyHex: testPubKeyHex,
            defaults: defaults,
            fileURL: fileURL,
            useKeychain: false
        )
        XCTAssertEqual(restoredFromDefaults?.payload.licenseIdHex, "112233445566")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path), "Expected self-heal of license file")

        // Simulate UserDefaults cleared while Application Support file survived
        defaults.removePersistentDomain(forName: suiteName)
        let restoredFromFile = KeychainStore.loadVerifiedLicense(
            nowDay: 200,
            pubKeyHex: testPubKeyHex,
            defaults: defaults,
            fileURL: fileURL,
            useKeychain: false
        )
        XCTAssertEqual(restoredFromFile?.payload.licenseIdHex, "112233445566")

        // Deactivate clears all persistence layers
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
    }

    // MARK: - Lease verification

    private func signedLease(
        body: String,
        key: Curve25519.Signing.PrivateKey
    ) throws -> (body: String, sigHex: String, pubKeyHex: String) {
        var msg = Data("GAMEPAD-PRO-LEASE-V1\u{00}".utf8)
        msg.append(Data(body.utf8))
        let sig = try key.signature(for: msg)
        return (body, sig.hexEncodedString(), key.publicKey.rawRepresentation.hexEncodedString())
    }

    func testLeaseBearerValidClaims() throws {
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
        // Tampered expiry no longer matches the signature.
        XCTAssertNil(LicenseVerifier.verifyLeaseBearer(
            leaseBody: "LEASE1|112233445566|ios-abcdef|active|\(now + 999_999)|0f",
            leaseSigHex: valid.sigHex,
            nowEpochSecs: now,
            pubKeyHex: valid.pubKeyHex
        ))
        // Signature from a different key.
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

        XCTAssertNil(LicenseVerifier.verifyLeaseBearer(
            leaseBody: "LEASE1|112233445566|ios-abcdef|active|\(now + 1800)",
            leaseSigHex: valid.sigHex,
            nowEpochSecs: now,
            pubKeyHex: valid.pubKeyHex
        ))
        XCTAssertNil(LicenseVerifier.verifyLeaseBearer(
            leaseBody: valid.body,
            leaseSigHex: "zz",
            nowEpochSecs: now,
            pubKeyHex: valid.pubKeyHex
        ))
    }
}
