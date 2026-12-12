import Foundation
import Security

public struct TrustedDevice: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let publicKeyBase64: String
    public let pairedAt: Date
    public let sessionKeyBase64: String?
    public let lastIp: String?

    public init(
        id: String,
        name: String,
        publicKeyBase64: String,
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
    private let service = "com.pokepad.host.trusted-devices"
    private let account = "devices-v1"

    public init() {}

    public func loadDevices() -> [TrustedDevice] {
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
        return (try? JSONDecoder().decode([TrustedDevice].self, from: data)) ?? []
    }

    public func saveDevice(_ device: TrustedDevice) {
        var devices = loadDevices().filter { $0.id != device.id }
        devices.append(device)
        persist(devices)
    }

    public func revokeDevice(id: String) {
        let remaining = loadDevices().filter { $0.id != id }
        persist(remaining)
    }

    public func isTrusted(deviceId: String) -> Bool {
        loadDevices().contains { $0.id == deviceId }
    }

    private func persist(_ devices: [TrustedDevice]) {
        guard let data = try? JSONEncoder().encode(devices) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
        var addQuery = query
        addQuery[kSecValueData as String] = data
        SecItemAdd(addQuery as CFDictionary, nil)
    }
}
