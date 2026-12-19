import Foundation
import Security

/// A paired host, with the same fields as the Android `TrustedHost`.
/// `rootPskBase64` is the long-term re-authentication key; the whole record
/// list lives only in the iOS Keychain (this-device-only, available after
/// first unlock). There is no plaintext fallback: Keychain failures surface
/// as errors and pairing/reconnect fail closed.
public struct TrustedHost: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var address: String
    public var port: Int
    public var deviceIdHex: String
    public var rootPskBase64: String

    public init(
        id: String,
        name: String,
        address: String,
        port: Int,
        deviceIdHex: String,
        rootPskBase64: String
    ) {
        self.id = id
        self.name = name
        self.address = address
        self.port = port
        self.deviceIdHex = deviceIdHex
        self.rootPskBase64 = rootPskBase64
    }

    public var isWellFormed: Bool {
        !id.isEmpty && id.allSatisfy { $0.isHexDigit }
            && !address.isEmpty && port > 0 && port <= 65535
            && deviceIdHex.count == 32 && deviceIdHex.allSatisfy { $0.isHexDigit }
            && Data(base64Encoded: rootPskBase64)?.count == 32
    }
}

public enum TrustedHostStoreError: Error, LocalizedError {
    case keychain(OSStatus)
    case corruptData

    public var errorDescription: String? {
        switch self {
        case .keychain(let status):
            return "Keychain error (\(status)). Trusted hosts could not be read or saved; re-pair to restore trust."
        case .corruptData:
            return "Stored trusted hosts are corrupt. Clear trusted hosts and re-pair."
        }
    }
}

public final class TrustedHostStore {
    private let service = "com.gamepad.remote.ios.trusted-hosts"
    private let account = "hosts-v2"
    private let defaults: UserDefaults
    private let lastHostKey = "gamepad_last_host_id"

    public private(set) var storageError: String?
    private let lock = NSLock()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var lastHostId: String? {
        get { defaults.string(forKey: lastHostKey) }
        set {
            if let newValue {
                defaults.set(newValue, forKey: lastHostKey)
            } else {
                defaults.removeObject(forKey: lastHostKey)
            }
        }
    }

    private func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    /// Returns the stored hosts, or an empty list when none are stored.
    /// Throws on Keychain/decoding failure instead of silently discarding
    /// trust records.
    public func loadTrustedHosts() throws -> [TrustedHost] {
        lock.lock()
        defer { lock.unlock() }
        return try loadTrustedHostsLocked()
    }

    private func loadTrustedHostsLocked() throws -> [TrustedHost] {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            storageError = nil
            return []
        }
        guard status == errSecSuccess, let data = item as? Data else {
            storageError = TrustedHostStoreError.keychain(status).errorDescription
            throw TrustedHostStoreError.keychain(status)
        }
        do {
            let hosts = try JSONDecoder().decode([TrustedHost].self, from: data)
            guard hosts.allSatisfy({ $0.isWellFormed }) else {
                storageError = TrustedHostStoreError.corruptData.errorDescription
                throw TrustedHostStoreError.corruptData
            }
            storageError = nil
            return hosts
        } catch {
            storageError = TrustedHostStoreError.corruptData.errorDescription
            throw TrustedHostStoreError.corruptData
        }
    }

    public func trustedHostsOrEmpty() -> [TrustedHost] {
        (try? loadTrustedHosts()) ?? []
    }

    public func saveTrustedHost(_ host: TrustedHost) throws {
        lock.lock()
        defer { lock.unlock() }
        // If existing records cannot be read, refuse to overwrite them:
        // replacing the blob would destroy the only copy of existing trust.
        var list = try loadTrustedHostsLocked().filter { $0.id != host.id }
        list.append(host)
        try persist(list)
        lastHostId = host.id
    }

    public func removeTrustedHost(id: String) throws {
        lock.lock()
        defer { lock.unlock() }
        let remaining = try loadTrustedHostsLocked().filter { $0.id != id }
        try persist(remaining)
        if lastHostId == id { lastHostId = nil }
    }

    public func clearAllTrustedHosts() throws {
        lock.lock()
        defer { lock.unlock() }
        let status = SecItemDelete(baseQuery() as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw TrustedHostStoreError.keychain(status)
        }
        lastHostId = nil
        storageError = nil
    }

    private func persist(_ list: [TrustedHost]) throws {
        let data: Data
        do {
            data = try JSONEncoder().encode(list)
        } catch {
            throw TrustedHostStoreError.corruptData
        }
        var attributes = baseQuery()
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let addStatus = SecItemAdd(attributes as CFDictionary, nil)
        if addStatus == errSecDuplicateItem {
            let update: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            ]
            let updateStatus = SecItemUpdate(baseQuery() as CFDictionary, update as CFDictionary)
            guard updateStatus == errSecSuccess else {
                storageError = TrustedHostStoreError.keychain(updateStatus).errorDescription
                throw TrustedHostStoreError.keychain(updateStatus)
            }
        } else if addStatus != errSecSuccess {
            storageError = TrustedHostStoreError.keychain(addStatus).errorDescription
            throw TrustedHostStoreError.keychain(addStatus)
        }
        storageError = nil
    }
}
