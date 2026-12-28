#if os(macOS)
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
    func testLicenseStoreRetainsActivationAcrossAppUpdateAndDeactivatesCleanly() async throws {
        let suiteName = "com.gamepad.host.test.license.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("gamepad-host-test-\(UUID().uuidString)", isDirectory: true)
        let fileURL = tempDir.appendingPathComponent("license.json")
        defer { try? FileManager.default.removeItem(at: tempDir) }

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
        XCTAssertEqual(store1.payload?.licenseIdHex, "112233445566")

        // Simulate app update: new process launch with Keychain unavailable (CDHash changed)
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

        // Simulate file deleted while UserDefaults survived -> self-heals file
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

        // Deactivate clears activation across restarts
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
}
#endif
