#if os(macOS)
import Foundation
import Security

public struct TrustedDevice: Codable, Equatable, Identifiable, Sendable {
    public let id: String          // 32-char lowercase hex device_id
    public let name: String
    public let publicKeyBase64: String
    public let pairedAt: Date
    public let sessionKeyBase64: String? // 32-byte root_psk base64
    public let lastIp: String?

    public init(
        id: String,
        name: String,
        publicKeyBase64: String = "",
        pairedAt: Date,
        sessionKeyBase64: String? = nil,
        lastIp: String? = nil
    ) {
        self.id = id
        self.name = name
        self.publicKeyBase64 = publicKeyBase64
        self.pairedAt = pairedAt
        self.sessionKeyBase64 = sessionKeyBase64
        self.lastIp = lastIp
    }
}

public final class TrustedDeviceStore {
    private let service = "com.gamepad.host.trusted-devices"
    private let account = "devices-v2"

    public init() {}

    public func loadDevices() -> [TrustedDevice] {
        (try? loadDevicesChecked()) ?? []
    }

    public func loadDevicesChecked() throws -> [TrustedDevice] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return []
        }
        guard status == errSecSuccess, let data = result as? Data else {
            throw NSError(
                domain: NSOSStatusErrorDomain,
                code: Int(status),
                userInfo: [NSLocalizedDescriptionKey: "Keychain read failed (OSStatus \(status))"]
            )
        }
        return try JSONDecoder().decode([TrustedDevice].self, from: data)
    }

    public func saveDevice(_ device: TrustedDevice) throws {
        var devices = try loadDevicesChecked().filter { $0.id != device.id }
        devices.append(device)
        try persist(devices)
    }

    public func revokeDevice(id: String) throws {
        let remaining = try loadDevicesChecked().filter { $0.id != id }
        try persist(remaining)
    }

    public func device(for id: String) -> TrustedDevice? {
        loadDevices().first { $0.id == id }
    }

    private func persist(_ devices: [TrustedDevice]) throws {
        let data = try JSONEncoder().encode(devices)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attrsToUpdate: [String: Any] = [
            kSecValueData as String: data
        ]
        var status = SecItemUpdate(query as CFDictionary, attrsToUpdate as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(addQuery as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw NSError(
                domain: NSOSStatusErrorDomain,
                code: Int(status),
                userInfo: [NSLocalizedDescriptionKey: "Keychain save failed (OSStatus \(status))"]
            )
        }
    }
}
#endif
