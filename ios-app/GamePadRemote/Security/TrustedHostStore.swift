import Foundation
import Security

public struct TrustedHost: Codable, Equatable, Identifiable, Sendable {
    public let id: String          // hostId hex (16 bytes)
    public var name: String
    public var address: String
    public var port: UInt16
    public let deviceIdHex: String // client deviceId hex (16 bytes)
    public let rootPskBase64: String
    public var lastConnectedMs: Int64

    public init(
        id: String,
        name: String,
        address: String,
        port: UInt16,
        deviceIdHex: String,
        rootPskBase64: String,
        lastConnectedMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.id = id
        self.name = name
        self.address = address
        self.port = port
        self.deviceIdHex = deviceIdHex
        self.rootPskBase64 = rootPskBase64
        self.lastConnectedMs = lastConnectedMs
    }
}

/// Stores trusted hosts and their 32-byte root PSKs strictly in the iOS Keychain (no plaintext fallback).
public final class TrustedHostStore {
    private let service = "com.neeljadhav.gamepadremote.trusted-hosts.v2"
    private let account = "trusted_hosts_json"
    private let lock = NSLock()

    public init() {}

    public func loadAll() -> [TrustedHost] {
        lock.lock()
        defer { lock.unlock() }
        return loadAllUnlocked()
    }

    public func upsert(_ host: TrustedHost) {
        lock.lock()
        defer { lock.unlock() }
        var all = loadAllUnlocked()
        if let idx = all.firstIndex(where: { $0.id == host.id }) {
            all[idx] = host
        } else {
            all.insert(host, at: 0)
        }
        saveAllUnlocked(all)
    }

    public func remove(hostId: String) {
        lock.lock()
        defer { lock.unlock() }
        var all = loadAllUnlocked()
        all.removeAll { $0.id == hostId }
        saveAllUnlocked(all)
    }

    public func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }

    private func loadAllUnlocked() -> [TrustedHost] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return []
        }
        return (try? JSONDecoder().decode([TrustedHost].self, from: data)) ?? []
    }

    @discardableResult
    private func saveAllUnlocked(_ hosts: [TrustedHost]) -> Bool {
        guard let data = try? JSONEncoder().encode(hosts) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        let status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            for (k, v) in attributes { addQuery[k] = v }
            return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }
}
