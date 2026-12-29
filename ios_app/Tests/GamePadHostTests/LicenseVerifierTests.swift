#if os(macOS)
import CryptoKit
import XCTest
@testable import GamePadHost

final class LicenseVerifierTests: XCTestCase {
    private let testPubKey: [UInt8] = [
        0x21, 0x52, 0xf8, 0xd1, 0x9b, 0x79, 0x1d, 0x24,
        0x45, 0x32, 0x42, 0xe1, 0x5f, 0x2e, 0xab, 0x6c,
        0xb7, 0xcf, 0xfa, 0x7b, 0x6a, 0x5e, 0xd3, 0x00,
        0x97, 0x96, 0x0e, 0x06, 0x98, 0x81, 0xdb, 0x12
    ]
    private let lifetimeKey =
        "GPP1-047H2-8HK8H-APC03-40004-QDRKV-ZR5WS-CFKC2-Y9VGC-83E62-F38EN-N3AS0-MCTR0-HTRA6-GEW0V-KER0A-4BZGM-Y760B-C3JM6-HVTH2-J0RVC-WFETY-N6WJZ-FB3XW-P7YAA-0WWWG"
    private let timedKey =
        "GPP1-047TN-EYCVQ-QFY03-407TE-FTXPK-S13H9-TNY4A-E47HP-G2HMF-8K4JY-0R8QE-24MPB-ES07W-AMN1C-56ZS8-R49BJ-8KXYT-RGJW1-C1WV3-S5S4S-ECTEM-Y87MN-2BT0W-Z4SM4-1NMNA"

    func testShardedPubKeyReconstructionMatchesExpectedDigest() {
        let pub = Data(LicenseVerifier.reconstructPubKey())
        let digest = SHA256.hash(data: pub).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(digest, "bab6188b8f082fbfdff28cc14ed53367eb23708887755c20829aacd496d4c889")
        XCTAssertEqual(LicenseVerifier.reconstructLicDomain().count, 19)
        XCTAssertEqual(LicenseVerifier.reconstructLeaseDomain().count, 21)
    }

    func testVerifiesLifetimeVector() {
        let res = LicenseVerifier.verify(
            keyStr: lifetimeKey,
            nowDay: 200,
            pubKeyBytes: testPubKey,
            requiredFlag: LicenseVerifier.flagMacOS
        )
        guard case .valid(let payload, _) = res else {
            return XCTFail("Expected valid, got \(res)")
        }
        XCTAssertEqual(payload.licenseIdHex, "112233445566")
        XCTAssertTrue(payload.isLifetime)
        XCTAssertTrue(payload.hasAccentThemes)
        XCTAssertEqual(payload.flags, 0x0F)
    }

    func testRejectsExpiredRollbackAndRevoked() {
        if case .invalid = LicenseVerifier.verify(keyStr: timedKey, nowDay: 400, pubKeyBytes: testPubKey) {
            XCTFail("Expected timed key valid at day 400")
        }
        if case .valid = LicenseVerifier.verify(keyStr: timedKey, nowDay: 501, pubKeyBytes: testPubKey) {
            XCTFail("Expected expired key rejected")
        }
        if case .valid = LicenseVerifier.verify(keyStr: timedKey, nowDay: 300, highWaterDay: 505, pubKeyBytes: testPubKey) {
            XCTFail("Expected clock rollback rejected")
        }
        if case .valid = LicenseVerifier.verify(
            keyStr: lifetimeKey,
            nowDay: 200,
            pubKeyBytes: testPubKey,
            revokedIds: ["112233445566"]
        ) {
            XCTFail("Expected revoked key rejected")
        }
    }

    @MainActor
    func testLicenseStoreEncryptsDiskFileAndFailsClosedWithoutServerLease() async throws {
        let suiteName = "com.gamepad.host.test.license.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("gamepad-host-test-\(UUID().uuidString)", isDirectory: true)
        let fileURL = tempDir.appendingPathComponent("license.enc")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Production mode (enableServerRequests: true) must NOT unlock offline without a valid server lease.
        let strictStore = LicenseStore(
            storageFileURL: fileURL,
            defaults: defaults,
            useKeychain: false,
            pubKeyBytes: testPubKey,
            startHeartbeat: false,
            enableServerRequests: true
        )
        let strictOk = await strictStore.activate(lifetimeKey, nowDay: 200)
        XCTAssertFalse(strictOk)
        XCTAssertFalse(strictStore.isActivated)

        // Offline test harness mode (enableServerRequests: false) verifies encrypted persistence & self-healing.
        let store1 = LicenseStore(
            storageFileURL: fileURL,
            defaults: defaults,
            useKeychain: false,
            pubKeyBytes: testPubKey,
            startHeartbeat: false,
            enableServerRequests: false
        )
        XCTAssertFalse(store1.isActivated)
        let activated = await store1.activate(lifetimeKey, nowDay: 200)
        XCTAssertTrue(activated)
        XCTAssertTrue(store1.isActivated)
        XCTAssertTrue(store1.hasAccentThemes)
        XCTAssertEqual(store1.payload?.licenseIdHex, "112233445566")

        // Verify disk file is encrypted (GPENC2) and contains zero plaintext key substrings
        let rawDisk = try Data(contentsOf: fileURL)
        XCTAssertTrue(rawDisk.starts(with: Data("GPENC2".utf8)))
        XCTAssertNil(String(data: rawDisk, encoding: .utf8)?.range(of: "GPP1-"))

        let store2 = LicenseStore(
            storageFileURL: fileURL,
            defaults: defaults,
            useKeychain: false,
            pubKeyBytes: testPubKey,
            startHeartbeat: false,
            enableServerRequests: false
        )
        store2.loadAndVerifyLocal(nowDay: 250)
        XCTAssertTrue(store2.isActivated)
        XCTAssertEqual(store2.payload?.licenseIdHex, "112233445566")

        try FileManager.default.removeItem(at: fileURL)
        let store3 = LicenseStore(
            storageFileURL: fileURL,
            defaults: defaults,
            useKeychain: false,
            pubKeyBytes: testPubKey,
            startHeartbeat: false,
            enableServerRequests: false
        )
        store3.loadAndVerifyLocal(nowDay: 260)
        XCTAssertTrue(store3.isActivated)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))

        store3.deactivate()
        XCTAssertFalse(store3.isActivated)
        let store4 = LicenseStore(
            storageFileURL: fileURL,
            defaults: defaults,
            useKeychain: false,
            pubKeyBytes: testPubKey,
            startHeartbeat: false,
            enableServerRequests: false
        )
        store4.loadAndVerifyLocal(nowDay: 260)
        XCTAssertFalse(store4.isActivated)
    }

    func testLeaseBearerValidAndRejectsTamperedRevokedOrExpired() throws {
        let key = Curve25519.Signing.PrivateKey()
        let pub = [UInt8](key.publicKey.rawRepresentation)
        let now: Int64 = 1_800_000_000
        func sign(_ body: String) throws -> String {
            var msg = LicenseVerifier.reconstructLeaseDomain()
            msg.append(Data(body.utf8))
            return try key.signature(for: msg).map { String(format: "%02x", $0) }.joined()
        }
        let body = "LEASE1|112233445566|ios-abcdef|active|\(now + 1800)|0f"
        let sig = try sign(body)
        let claims = LicenseVerifier.verifyLeaseBearer(
            leaseBody: body, leaseSigHex: sig, nowEpochSecs: now, pubKeyBytes: pub
        )
        XCTAssertEqual(claims?.licenseIdHex, "112233445566")
        XCTAssertEqual(claims?.deviceId, "ios-abcdef")
        XCTAssertEqual(claims?.leasedUntilUnix, now + 1800)
        XCTAssertEqual(claims?.flags, 0x0f)

        // Revoked ID rejected
        XCTAssertNil(LicenseVerifier.verifyLeaseBearer(
            leaseBody: body, leaseSigHex: sig, nowEpochSecs: now, pubKeyBytes: pub,
            revokedIds: ["112233445566"]
        ))
        // Exact boundary now == leasedUntil rejected
        XCTAssertNil(LicenseVerifier.verifyLeaseBearer(
            leaseBody: body, leaseSigHex: sig, nowEpochSecs: now + 1800, pubKeyBytes: pub
        ))
        XCTAssertNil(LicenseVerifier.verifyLeaseBearer(
            leaseBody: "LEASE1|112233445566|ios-abcdef|active|\(now + 999_999)|0f",
            leaseSigHex: sig, nowEpochSecs: now, pubKeyBytes: pub
        ))
        let expiredBody = "LEASE1|112233445566|ios-abcdef|active|\(now - 1)|0f"
        XCTAssertNil(LicenseVerifier.verifyLeaseBearer(
            leaseBody: expiredBody, leaseSigHex: try sign(expiredBody),
            nowEpochSecs: now, pubKeyBytes: pub
        ))
    }
}
#endif
