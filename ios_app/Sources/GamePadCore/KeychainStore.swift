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
    private static let licenseDefaultsKey = "com.gamepad.license.key.v1"
    private static let leaseDefaultsKey = "com.gamepad.license.lease.v1"
    private static let highWaterDayKey = "com.gamepad.license.high_water_day.v1"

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

    // MARK: - Durable License Persistence (survives app updates & re-signing)

    private static func defaultLicenseFileURL() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return base.appendingPathComponent("GamePad", isDirectory: true)
            .appendingPathComponent("license.key")
    }

    private static func readLicenseFile(at url: URL?) -> String? {
        guard let url,
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            return nil
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func writeLicenseFile(_ key: String?, at url: URL?) {
        guard let url else { return }
        let fm = FileManager.default
        if let key {
            let dir = url.deletingLastPathComponent()
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try? key.write(to: url, atomically: true, encoding: .utf8)
        } else {
            try? fm.removeItem(at: url)
        }
    }

    public static func licenseHighWaterDay(defaults: UserDefaults = .standard) -> Int {
        max(0, defaults.integer(forKey: highWaterDayKey))
    }

    public static func recordLicenseHighWaterDay(_ day: Int, defaults: UserDefaults = .standard) {
        let current = licenseHighWaterDay(defaults: defaults)
        if day > current {
            defaults.set(day, forKey: highWaterDayKey)
        }
    }

    /// Loads the stored license key across Keychain, Application Support, and UserDefaults.
    /// Self-heals missing mirrors so an activated license is retained across app updates.
    public static func loadLicenseKey(
        defaults: UserDefaults = .standard,
        fileURL: URL? = nil,
        useKeychain: Bool = true
    ) -> String? {
        let resolvedURL = fileURL ?? defaultLicenseFileURL()
        let keychainKey = useKeychain
            ? load(account: "license_key").flatMap { String(data: $0, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            : nil
        let fileKey = readLicenseFile(at: resolvedURL)
        let defaultsKey = defaults.string(forKey: licenseDefaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines)

        let candidates = [keychainKey, fileKey, defaultsKey].compactMap { key -> String? in
            guard let key, !key.isEmpty else { return nil }
            return key
        }
        return candidates.first
    }

    /// Loads and cryptographically verifies the stored license across all persistence layers,
    /// automatically repairing any layer cleared or invalidated during an app update.
    public static func loadVerifiedLicense(
        nowDay: Int = LicenseVerifier.currentDay(),
        pubKeyHex: String = LicenseVerifier.licensePubKeyHex,
        defaults: UserDefaults = .standard,
        fileURL: URL? = nil,
        useKeychain: Bool = true
    ) -> (payload: LicensePayload, rawKey: String)? {
        let resolvedURL = fileURL ?? defaultLicenseFileURL()
        recordLicenseHighWaterDay(nowDay, defaults: defaults)
        let highWater = licenseHighWaterDay(defaults: defaults)

        var candidates: [String] = []
        if useKeychain,
           let data = load(account: "license_key"),
           let str = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !str.isEmpty {
            candidates.append(str)
        }
        if let fileKey = readLicenseFile(at: resolvedURL), !candidates.contains(fileKey) {
            candidates.append(fileKey)
        }
        if let defKey = defaults.string(forKey: licenseDefaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !defKey.isEmpty,
           !candidates.contains(defKey) {
            candidates.append(defKey)
        }

        for candidate in candidates {
            if case let .valid(payload, normalized) = LicenseVerifier.verify(
                keyStr: candidate,
                nowDay: nowDay,
                highWaterDay: highWater,
                pubKeyHex: pubKeyHex
            ) {
                // Self-heal all persistence mirrors so future updates retain activation.
                saveLicenseKey(normalized, defaults: defaults, fileURL: resolvedURL, useKeychain: useKeychain)
                return (payload, normalized)
            }
        }
        return nil
    }

    public static func saveLicenseKey(
        _ key: String?,
        defaults: UserDefaults = .standard,
        fileURL: URL? = nil,
        useKeychain: Bool = true
    ) {
        let resolvedURL = fileURL ?? defaultLicenseFileURL()
        if let key {
            let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
            if useKeychain, let data = trimmed.data(using: .utf8) {
                save(account: "license_key", data: data)
            }
            writeLicenseFile(trimmed, at: resolvedURL)
            defaults.set(trimmed, forKey: licenseDefaultsKey)
        } else {
            if useKeychain {
                delete(account: "license_key")
            }
            writeLicenseFile(nil, at: resolvedURL)
            defaults.removeObject(forKey: licenseDefaultsKey)
        }
    }

    // MARK: - Server lease storage

    /// Stores the signed lease (`body + "\n" + sigHex`) in Keychain with
    /// a UserDefaults mirror, matching the license key layers. Passing
    /// nil clears both. Callers verify the lease before storing and
    /// again before presenting it; storage itself does no checking.
    public static func saveLicenseLease(
        _ lease: SignedLease?,
        defaults: UserDefaults = .standard,
        useKeychain: Bool = true
    ) {
        if let lease {
            let stored = lease.body + "\n" + lease.sigHex
            if useKeychain, let data = stored.data(using: .utf8) {
                save(account: "license_lease", data: data)
            }
            defaults.set(stored, forKey: leaseDefaultsKey)
        } else {
            if useKeychain {
                delete(account: "license_lease")
            }
            defaults.removeObject(forKey: leaseDefaultsKey)
        }
    }

    public static func loadLicenseLease(
        defaults: UserDefaults = .standard,
        useKeychain: Bool = true
    ) -> SignedLease? {
        let candidates: [String?] = [
            useKeychain
                ? load(account: "license_lease").flatMap { String(data: $0, encoding: .utf8) }
                : nil,
            defaults.string(forKey: leaseDefaultsKey)
        ]
        for candidate in candidates {
            guard let candidate else { continue }
            let parts = candidate.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            if parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty {
                return SignedLease(body: parts[0], sigHex: parts[1])
            }
        }
        return nil
    }
}
