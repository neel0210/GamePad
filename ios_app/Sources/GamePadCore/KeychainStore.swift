import CryptoKit
import Foundation
import Security

public struct TrustedHostRecord: Codable, Equatable, Identifiable, Sendable {
    public let hostIdHex: String
    public var name: String
    public var lastAddress: String
    public var port: Int
    public let rootPskBase64: String
    public var lastConnected: Date

    public var id: String { hostIdHex }

    public var rootPskData: Data? {
        Data(base64Encoded: rootPskBase64)
    }
}

public enum KeychainStore {
    private static let service = "com.gamepad.remote.ios"
    private static let legacyLicenseDefaultsKey = "com.gamepad.license.key.v1"
    private static let legacyLeaseDefaultsKey = "com.gamepad.license.lease.v1"
    private static let sealedLicenseDefaultsKey = "com.gamepad.license.key.enc.v2"
    private static let sealedLeaseDefaultsKey = "com.gamepad.license.lease.enc.v2"
    private static let highWaterDayKey = "com.gamepad.license.high_water_day.v1"
    private static let highWaterUnixKey = "com.gamepad.license.high_water_unix.v1"
    private static let envelopeMagic = Data("GPENC2".utf8)
    private static let envelopeAad = Data("gamepad-ios-lic-v2".utf8)

    public static func load(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else {
            return nil
        }
        return result as? Data
    }

    public static func save(account: String, data: Data) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attrsToUpdate: [String: Any] = [
            kSecValueData as String: data
        ]
        let status = SecItemUpdate(query as CFDictionary, attrsToUpdate as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        } else if status != errSecSuccess {
            SecItemDelete(query as CFDictionary)
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    public static func delete(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }

    public static func deviceId() -> Data {
        if let existing = load(account: "device_id"), existing.count == 16 {
            return existing
        }
        let fresh = CryptoEngine.randomBytes(16)
        save(account: "device_id", data: fresh)
        return fresh
    }

    public static func loadTrustedHosts() -> [TrustedHostRecord] {
        guard let data = load(account: "trusted_hosts"),
              let list = try? JSONDecoder().decode([TrustedHostRecord].self, from: data) else {
            return []
        }
        return list.sorted { $0.lastConnected > $1.lastConnected }
    }

    public static func saveTrustedHosts(_ hosts: [TrustedHostRecord]) {
        guard let data = try? JSONEncoder().encode(hosts) else { return }
        save(account: "trusted_hosts", data: data)
    }

    public static func upsertTrustedHost(_ record: TrustedHostRecord) {
        var hosts = loadTrustedHosts()
        hosts.removeAll { $0.hostIdHex == record.hostIdHex }
        hosts.insert(record, at: 0)
        saveTrustedHosts(hosts)
    }

    public static func removeTrustedHost(hostIdHex: String) {
        var hosts = loadTrustedHosts()
        hosts.removeAll { $0.hostIdHex == hostIdHex }
        saveTrustedHosts(hosts)
    }

    // MARK: - Encrypted License & High-Water Persistence

    private static func legacyLicenseFileURL() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return base.appendingPathComponent("GamePad", isDirectory: true)
            .appendingPathComponent("license.key")
    }

    private static func fallbackKey() -> SymmetricKey {
        let bundleId = Bundle.main.bundleIdentifier ?? "com.gamepad.remote.ios"
        let ikm = SymmetricKey(data: Data((bundleId + "|gp-ios-vault-v2").utf8))
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikm,
            salt: Data([0x71, 0x3a, 0x9c, 0xe4, 0x15, 0xb8, 0x4d, 0x22]),
            info: envelopeAad,
            outputByteCount: 32
        )
    }

    private static func sealText(_ text: String) -> Data? {
        guard let box = try? ChaChaPoly.seal(Data(text.utf8), using: fallbackKey(), authenticating: envelopeAad) else {
            return nil
        }
        var out = Data(capacity: envelopeMagic.count + box.combined.count)
        out.append(envelopeMagic)
        out.append(box.combined)
        return out
    }

    private static func openOrMigrateData(_ data: Data) -> String? {
        if data.count > envelopeMagic.count, data.prefix(envelopeMagic.count) == envelopeMagic {
            let combined = data.dropFirst(envelopeMagic.count)
            guard let box = try? ChaChaPoly.SealedBox(combined: combined),
                  let pt = try? ChaChaPoly.open(box, using: fallbackKey(), authenticating: envelopeAad),
                  let str = String(data: pt, encoding: .utf8) else {
                return nil
            }
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        guard let legacy = String(data: data, encoding: .utf8) else { return nil }
        let trimmed = legacy.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func purgePlaintextMirrors(defaults: UserDefaults, fileURL: URL?) {
        defaults.removeObject(forKey: legacyLicenseDefaultsKey)
        defaults.removeObject(forKey: legacyLeaseDefaultsKey)
        if let url = fileURL ?? legacyLicenseFileURL() {
            try? FileManager.default.removeItem(at: url)
        }
    }

    public static func licenseHighWaterDay(
        defaults: UserDefaults = .standard,
        useKeychain: Bool = true
    ) -> Int {
        let defVal = max(0, defaults.integer(forKey: highWaterDayKey))
        guard useKeychain,
              let data = load(account: "license_hw_day"),
              let str = String(data: data, encoding: .utf8),
              let kcVal = Int(str) else {
            return defVal
        }
        return max(defVal, kcVal)
    }

    public static func recordLicenseHighWaterDay(
        _ day: Int,
        defaults: UserDefaults = .standard,
        useKeychain: Bool = true
    ) {
        let next = max(day, licenseHighWaterDay(defaults: defaults, useKeychain: useKeychain))
        defaults.set(next, forKey: highWaterDayKey)
        if useKeychain, let data = String(next).data(using: .utf8) {
            save(account: "license_hw_day", data: data)
        }
    }

    public static func licenseHighWaterUnix(
        defaults: UserDefaults = .standard,
        useKeychain: Bool = true
    ) -> Int64 {
        let defVal = Int64(max(0, defaults.integer(forKey: highWaterUnixKey)))
        guard useKeychain,
              let data = load(account: "license_hw_unix"),
              let str = String(data: data, encoding: .utf8),
              let kcVal = Int64(str) else {
            return defVal
        }
        return max(defVal, kcVal)
    }

    public static func recordLicenseHighWaterUnix(
        _ unixSecs: Int64,
        defaults: UserDefaults = .standard,
        useKeychain: Bool = true
    ) {
        let next = max(unixSecs, licenseHighWaterUnix(defaults: defaults, useKeychain: useKeychain))
        defaults.set(Int(clamping: next), forKey: highWaterUnixKey)
        if useKeychain, let data = String(next).data(using: .utf8) {
            save(account: "license_hw_unix", data: data)
        }
    }

    /// Loads the stored license key from iOS Keychain (`useKeychain == true`), migrating
    /// and scrubbing any legacy plaintext file or UserDefaults copy on sight.
    public static func loadLicenseKey(
        defaults: UserDefaults = .standard,
        fileURL: URL? = nil,
        useKeychain: Bool = true
    ) -> String? {
        let resolvedURL = fileURL ?? legacyLicenseFileURL()

        if useKeychain {
            if let kcData = load(account: "license_key"),
               let kcStr = String(data: kcData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !kcStr.isEmpty {
                purgePlaintextMirrors(defaults: defaults, fileURL: resolvedURL)
                defaults.removeObject(forKey: sealedLicenseDefaultsKey)
                return kcStr
            }
            // One-time migration from legacy file / defaults into Keychain, then scrub.
            let legacyFile = resolvedURL.flatMap { try? Data(contentsOf: $0) }.flatMap(openOrMigrateData)
            let legacyDef = defaults.string(forKey: legacyLicenseDefaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let sealedDef = defaults.data(forKey: sealedLicenseDefaultsKey).flatMap(openOrMigrateData)
            let migrated = [legacyFile, sealedDef, legacyDef].compactMap { s -> String? in
                guard let s, !s.isEmpty else { return nil }
                return s
            }.first
            if let migrated, let data = migrated.data(using: .utf8) {
                save(account: "license_key", data: data)
            }
            purgePlaintextMirrors(defaults: defaults, fileURL: resolvedURL)
            defaults.removeObject(forKey: sealedLicenseDefaultsKey)
            return migrated
        }

        // Non-Keychain unit-test mode: encrypted file + encrypted UserDefaults only.
        let fileCandidate = resolvedURL.flatMap { try? Data(contentsOf: $0) }.flatMap(openOrMigrateData)
        let sealedDef = defaults.data(forKey: sealedLicenseDefaultsKey).flatMap(openOrMigrateData)
        let legacyDef = defaults.string(forKey: legacyLicenseDefaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
        defaults.removeObject(forKey: legacyLicenseDefaultsKey)
        return [fileCandidate, sealedDef, legacyDef].compactMap { s -> String? in
            guard let s, !s.isEmpty else { return nil }
            return s
        }.first
    }

    public static func loadVerifiedLicense(
        nowDay: Int = LicenseVerifier.currentDay(),
        pubKeyHex: String? = nil,
        defaults: UserDefaults = .standard,
        fileURL: URL? = nil,
        useKeychain: Bool = true
    ) -> (payload: LicensePayload, rawKey: String)? {
        let resolvedURL = fileURL ?? legacyLicenseFileURL()
        recordLicenseHighWaterDay(nowDay, defaults: defaults, useKeychain: useKeychain)
        let highWater = licenseHighWaterDay(defaults: defaults, useKeychain: useKeychain)

        guard let candidate = loadLicenseKey(defaults: defaults, fileURL: resolvedURL, useKeychain: useKeychain) else {
            return nil
        }
        if case let .valid(payload, normalized) = LicenseVerifier.verify(
            keyStr: candidate,
            nowDay: nowDay,
            highWaterDay: highWater,
            pubKeyHex: pubKeyHex
        ) {
            saveLicenseKey(normalized, defaults: defaults, fileURL: resolvedURL, useKeychain: useKeychain)
            return (payload, normalized)
        }
        return nil
    }

    public static func saveLicenseKey(
        _ key: String?,
        defaults: UserDefaults = .standard,
        fileURL: URL? = nil,
        useKeychain: Bool = true
    ) {
        let resolvedURL = fileURL ?? legacyLicenseFileURL()
        if let key {
            let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
            if useKeychain {
                if let data = trimmed.data(using: .utf8) {
                    save(account: "license_key", data: data)
                }
                purgePlaintextMirrors(defaults: defaults, fileURL: resolvedURL)
                defaults.removeObject(forKey: sealedLicenseDefaultsKey)
            } else if let sealed = sealText(trimmed) {
                if let url = resolvedURL {
                    let dir = url.deletingLastPathComponent()
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    try? sealed.write(to: url, options: .atomic)
                }
                defaults.set(sealed, forKey: sealedLicenseDefaultsKey)
                defaults.removeObject(forKey: legacyLicenseDefaultsKey)
            }
        } else {
            if useKeychain {
                delete(account: "license_key")
            }
            purgePlaintextMirrors(defaults: defaults, fileURL: resolvedURL)
            defaults.removeObject(forKey: sealedLicenseDefaultsKey)
        }
    }

    // MARK: - Server Lease Storage (Keychain-only in production)

    public static func saveLicenseLease(
        _ lease: SignedLease?,
        defaults: UserDefaults = .standard,
        useKeychain: Bool = true
    ) {
        if let lease {
            let stored = lease.body + "\n" + lease.sigHex
            if useKeychain {
                if let data = stored.data(using: .utf8) {
                    save(account: "license_lease", data: data)
                }
                defaults.removeObject(forKey: legacyLeaseDefaultsKey)
                defaults.removeObject(forKey: sealedLeaseDefaultsKey)
            } else if let sealed = sealText(stored) {
                defaults.set(sealed, forKey: sealedLeaseDefaultsKey)
                defaults.removeObject(forKey: legacyLeaseDefaultsKey)
            }
        } else {
            if useKeychain {
                delete(account: "license_lease")
            }
            defaults.removeObject(forKey: legacyLeaseDefaultsKey)
            defaults.removeObject(forKey: sealedLeaseDefaultsKey)
        }
    }

    public static func loadLicenseLease(
        defaults: UserDefaults = .standard,
        useKeychain: Bool = true
    ) -> SignedLease? {
        var rawCandidate: String?
        if useKeychain {
            if let kcData = load(account: "license_lease"),
               let kcStr = String(data: kcData, encoding: .utf8) {
                rawCandidate = kcStr
            } else if let legacy = defaults.string(forKey: legacyLeaseDefaultsKey) {
                rawCandidate = legacy
                if let data = legacy.data(using: .utf8) {
                    save(account: "license_lease", data: data)
                }
            }
            defaults.removeObject(forKey: legacyLeaseDefaultsKey)
            defaults.removeObject(forKey: sealedLeaseDefaultsKey)
        } else {
            rawCandidate = defaults.data(forKey: sealedLeaseDefaultsKey).flatMap(openOrMigrateData)
                ?? defaults.string(forKey: legacyLeaseDefaultsKey)
            defaults.removeObject(forKey: legacyLeaseDefaultsKey)
        }

        guard let rawCandidate else { return nil }
        let parts = rawCandidate.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return SignedLease(body: parts[0], sigHex: parts[1])
    }
}
