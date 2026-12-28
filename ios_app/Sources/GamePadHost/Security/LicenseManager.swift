#if os(macOS)
import CryptoKit
import Foundation
import Security

public struct LicensePayload: Equatable, Sendable {
    public let version: UInt8
    public let flags: UInt8
    public let licenseIdHex: String
    public let issuedDay: UInt16
    public let expiresDay: UInt16

    public var isLifetime: Bool { expiresDay == 0 }
}

public enum LicenseVerificationResult: Equatable, Sendable {
    case valid(LicensePayload, String)
    case invalid(String)
}

/// Fields of a verified server lease:
/// `LEASE1|<license_id_hex>|<device_id>|<status>|<leased_until_unix>|<flags_hex>`.
/// Only `active`, unexpired leases produce claims.
public struct LeaseClaims: Equatable, Sendable {
    public let licenseIdHex: String
    public let deviceId: String
    public let leasedUntilUnix: Int64
    public let flags: Int
}

public enum LicenseVerifier {
    private static let domain = Data("GAMEPAD-PRO-LIC-V1\0".utf8)
    private static let leaseDomain = Data("GAMEPAD-PRO-LEASE-V1\0".utf8)
    public static let licenseVersion: UInt8 = 0x01
    private static let payloadLen = 12
    private static let sigLen = 64
    private static let blobLen = 78

    public static let epoch2025Secs: Int64 = 1_735_689_600
    public static let secsPerDay: Int64 = 86_400

    public static let flagWindows: UInt8 = 0x01
    public static let flagMacOS: UInt8 = 0x02
    public static let flagAndroid: UInt8 = 0x04
    public static let flagAccentThemes: UInt8 = 0x08

    public static let defaultServerUrl: String = {
        if let raw = Bundle.main.object(forInfoDictionaryKey: "GamePadLicenseURL") as? String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !trimmed.isEmpty { return trimmed }
        }
        return ""
    }()

    /// Dedicated GamePad Pro Ed25519 license verifying key (raw 32 bytes).
    public static let licenseVerifyingKeyBytes: [UInt8] = [
        0x17, 0x92, 0x36, 0x73, 0x29, 0x84, 0xb3, 0x9e,
        0xa4, 0x78, 0x8f, 0xaf, 0x08, 0x22, 0xb2, 0xf2,
        0x4f, 0x38, 0x9b, 0x2f, 0xd4, 0x2b, 0x19, 0x74,
        0xdd, 0x39, 0x92, 0x06, 0x2c, 0x63, 0xad, 0xde
    ]

    /// Compiled-in revocation list (12-char lowercase hex license IDs).
    public static let revokedLicenseIds: Set<String> = []

    public static func currentDay(nowEpochSecs: Int64 = Int64(Date().timeIntervalSince1970)) -> UInt16 {
        guard nowEpochSecs > epoch2025Secs else { return 0 }
        let days = (nowEpochSecs - epoch2025Secs) / secsPerDay
        return UInt16(min(days, Int64(UInt16.max)))
    }

    public static func verify(
        keyStr: String,
        nowDay: UInt16 = currentDay(),
        highWaterDay: UInt16 = 0,
        pubKeyBytes: [UInt8] = licenseVerifyingKeyBytes,
        revokedIds: Set<String> = revokedLicenseIds,
        requiredFlag: UInt8 = flagMacOS
    ) -> LicenseVerificationResult {
        let trimmed = keyStr.trimmingCharacters(in: .whitespacesAndNewlines)
        let upper = trimmed.uppercased()
        let body: String
        if upper.hasPrefix("GPP1-") {
            body = String(upper.dropFirst(5))
        } else if upper.hasPrefix("GPP1") {
            body = String(upper.dropFirst(4))
        } else {
            return .invalid("License key must start with GPP1-")
        }

        guard let raw = base32Decode(body) else {
            return .invalid("Invalid characters in license key")
        }
        guard raw.count == blobLen else {
            return .invalid("Invalid license key length")
        }

        let expectedCrc = (UInt16(raw[76]) << 8) | UInt16(raw[77])
        let actualCrc = crc16Ccitt(raw[0..<76])
        guard expectedCrc == actualCrc else {
            return .invalid("Typo detected in license key (checksum mismatch)")
        }

        let version = raw[0]
        guard version == licenseVersion else {
            return .invalid("Unsupported license version (\(version))")
        }

        let flags = raw[1]
        guard (flags & requiredFlag) != 0 else {
            return .invalid("License key is not valid for macOS")
        }

        let licenseIdHex = raw[2..<8].map { String(format: "%02x", $0) }.joined()
        if revokedIds.contains(licenseIdHex) {
            return .invalid("This license key has been revoked")
        }

        let issuedDay = (UInt16(raw[8]) << 8) | UInt16(raw[9])
        let expiresDay = (UInt16(raw[10]) << 8) | UInt16(raw[11])

        let effectiveDay = max(nowDay, highWaterDay)
        if expiresDay != 0 && effectiveDay > expiresDay {
            return .invalid("License key has expired")
        }
        if Int(nowDay) + 2 < Int(issuedDay) {
            return .invalid("System clock is behind license issue date")
        }

        guard let pubKey = try? Curve25519.Signing.PublicKey(rawRepresentation: pubKeyBytes) else {
            return .invalid("Internal public key error")
        }
        var msg = Data(capacity: domain.count + payloadLen)
        msg.append(domain)
        msg.append(contentsOf: raw[0..<payloadLen])
        let sig = Data(raw[payloadLen..<(payloadLen + sigLen)])

        guard pubKey.isValidSignature(sig, for: msg) else {
            return .invalid("Invalid license signature")
        }

        let payload = LicensePayload(
            version: version,
            flags: flags,
            licenseIdHex: licenseIdHex,
            issuedDay: issuedDay,
            expiresDay: expiresDay
        )
        return .valid(payload, upper)
    }

    public static func verifyLease(
        leaseBody: String,
        leaseSigHex: String,
        expectedLicenseId: String,
        expectedDeviceId: String,
        nowEpochSecs: Int64 = Int64(Date().timeIntervalSince1970),
        pubKeyBytes: [UInt8] = licenseVerifyingKeyBytes
    ) -> Bool {
        let parts = leaseBody.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 6,
              parts[0] == "LEASE1",
              parts[1] == expectedLicenseId,
              parts[2] == expectedDeviceId,
              parts[3] == "active",
              let leasedUntil = Int64(parts[4]),
              nowEpochSecs <= leasedUntil,
              let sigData = hexToData(leaseSigHex),
              sigData.count == sigLen,
              let pubKey = try? Curve25519.Signing.PublicKey(rawRepresentation: pubKeyBytes)
        else { return false }

        var msg = Data(capacity: leaseDomain.count + leaseBody.utf8.count)
        msg.append(leaseDomain)
        msg.append(Data(leaseBody.utf8))
        return pubKey.isValidSignature(sigData, for: msg)
    }

    /// Verifies a lease presented by a peer as a bearer token: signature,
    /// `active` status, and expiry are checked, and the license/device
    /// ids are taken from the signed body itself. The host has no
    /// expected ids for a peer — the pairing device id is a different
    /// identifier from the lease device id — so possession of a valid,
    /// unexpired lease is the credential. The short server-side TTL
    /// (refreshed by the client's heartbeat) bounds how long a copied
    /// lease stays usable and how quickly revocation takes effect.
    public static func verifyLeaseBearer(
        leaseBody: String,
        leaseSigHex: String,
        nowEpochSecs: Int64 = Int64(Date().timeIntervalSince1970),
        pubKeyBytes: [UInt8] = licenseVerifyingKeyBytes
    ) -> LeaseClaims? {
        let parts = leaseBody.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 6,
              parts[0] == "LEASE1",
              parts[1].count == 12,
              parts[1].allSatisfy({ $0.isHexDigit }),
              !parts[2].isEmpty,
              parts[2].count <= 128,
              !parts[2].contains(where: { $0.isWhitespace }),
              parts[3] == "active",
              let leasedUntil = Int64(parts[4]),
              nowEpochSecs <= leasedUntil,
              let flags = parseFlagsHex(parts[5]),
              let sigData = hexToData(leaseSigHex),
              sigData.count == sigLen,
              let pubKey = try? Curve25519.Signing.PublicKey(rawRepresentation: pubKeyBytes)
        else { return nil }

        var msg = Data(capacity: leaseDomain.count + leaseBody.utf8.count)
        msg.append(leaseDomain)
        msg.append(Data(leaseBody.utf8))
        guard pubKey.isValidSignature(sigData, for: msg) else { return nil }

        return LeaseClaims(
            licenseIdHex: parts[1].lowercased(),
            deviceId: parts[2],
            leasedUntilUnix: leasedUntil,
            flags: flags
        )
    }

    private static func parseFlagsHex(_ raw: String) -> Int? {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if s.lowercased().hasPrefix("0x") {
            s = String(s.dropFirst(2))
        }
        guard !s.isEmpty, s.count <= 8, s.allSatisfy({ $0.isHexDigit }) else { return nil }
        return Int(s, radix: 16)
    }

    private static func hexToData(_ hex: String) -> Data? {
        let s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count % 2 == 0 else { return nil }
        var out = Data(capacity: s.count / 2)
        var idx = s.startIndex
        while idx < s.endIndex {
            let next = s.index(idx, offsetBy: 2)
            guard let byte = UInt8(s[idx..<next], radix: 16) else { return nil }
            out.append(byte)
            idx = next
        }
        return out
    }

    private static func crc16Ccitt(_ slice: ArraySlice<UInt8>) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for byte in slice {
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 {
                if (crc & 0x8000) != 0 {
                    crc = (crc << 1) ^ 0x1021
                } else {
                    crc <<= 1
                }
            }
        }
        return crc
    }

    private static func base32Decode(_ input: String) -> [UInt8]? {
        var out: [UInt8] = []
        out.reserveCapacity((input.count * 5) / 8 + 1)
        var acc: UInt32 = 0
        var bits: UInt32 = 0
        for ch in input {
            let c = ch.uppercased()
            if c == "-" || ch.isWhitespace { continue }
            let v: UInt32
            switch c {
            case "0", "O": v = 0
            case "1", "I", "L": v = 1
            case "2": v = 2
            case "3": v = 3
            case "4": v = 4
            case "5": v = 5
            case "6": v = 6
            case "7": v = 7
            case "8": v = 8
            case "9": v = 9
            case "A": v = 10
            case "B": v = 11
            case "C": v = 12
            case "D": v = 13
            case "E": v = 14
            case "F": v = 15
            case "G": v = 16
            case "H": v = 17
            case "J": v = 18
            case "K": v = 19
            case "M": v = 20
            case "N": v = 21
            case "P": v = 22
            case "Q": v = 23
            case "R": v = 24
            case "S": v = 25
            case "T": v = 26
            case "V": v = 27
            case "W": v = 28
            case "X": v = 29
            case "Y": v = 30
            case "Z": v = 31
            default: return nil
            }
            acc = (acc << 5) | v
            bits += 5
            while bits >= 8 {
                bits -= 8
                out.append(UInt8((acc >> bits) & 0xFF))
            }
        }
        if bits > 0 && (acc & ((1 << bits) - 1)) != 0 {
            return nil
        }
        return out
    }
}

private struct StoredLicenseRecord: Codable {
    var key: String?
    var lease: String?
    var leaseSig: String?
    var deviceId: String?
    var serverUrl: String?
    var plan: String?
    var highWaterDay: UInt16
}

private struct ServerActivateResp: Decodable {
    let ok: Bool
    let error: String?
    let plan: String?
    let lease: String?
    let lease_sig: String?
    let copies_used: Int?
    let max_copies: Int?
}

@available(macOS 13.0, *)
public final class LicenseStore: ObservableObject {
    @Published public private(set) var isActivated: Bool = false
    @Published public private(set) var payload: LicensePayload?
    @Published public var error: String?
    @Published public var serverUrl: String = LicenseVerifier.defaultServerUrl
    @Published public var isBusy: Bool = false
    @Published public private(set) var plan: String?
    @Published public private(set) var copiesUsed: Int?
    @Published public private(set) var maxCopies: Int?

    public var onActivationChanged: ((Bool) -> Void)?

    private let service = "com.gamepad.host.license"
    private let account = "pro-license-v1"
    private let defaultsKey = "com.gamepad.host.license.record.v1"
    private let storageFileURL: URL?
    private let defaultsSuite: UserDefaults
    private let useKeychain: Bool
    private let verifyingKeyBytes: [UInt8]
    private let enableServerRequests: Bool
    private var heartbeatTask: Task<Void, Never>?

    public init(
        storageFileURL: URL? = nil,
        defaults: UserDefaults? = nil,
        useKeychain: Bool = true,
        pubKeyBytes: [UInt8] = LicenseVerifier.licenseVerifyingKeyBytes,
        startHeartbeat: Bool = true,
        enableServerRequests: Bool = true
    ) {
        self.storageFileURL = storageFileURL ?? Self.defaultLicenseFileURL()
        self.defaultsSuite = defaults ?? UserDefaults(suiteName: "com.gamepad.host") ?? .standard
        self.useKeychain = useKeychain
        self.verifyingKeyBytes = pubKeyBytes
        self.enableServerRequests = enableServerRequests

        loadAndVerifyLocal()
        if startHeartbeat && enableServerRequests {
            heartbeatTask = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self else { break }
                    await self.heartbeat()
                    try? await Task.sleep(nanoseconds: 30_000_000_000)
                }
            }
        }
    }

    deinit {
        heartbeatTask?.cancel()
    }

    private static func defaultLicenseFileURL() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return base.appendingPathComponent("GamePadHost", isDirectory: true)
            .appendingPathComponent("license.json")
    }

    private func ensureDeviceId(_ rec: inout StoredLicenseRecord) -> String {
        if let id = rec.deviceId, !id.isEmpty { return id }
        let id = "mac-\(UUID().uuidString.lowercased())"
        rec.deviceId = id
        return id
    }

    private func resolveServerUrl(_ rec: StoredLicenseRecord) -> String {
        if let env = ProcessInfo.processInfo.environment["GAMEPAD_LICENSE_URL"],
           !env.trimmingCharacters(in: .whitespaces).isEmpty {
            return env.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }
        if let saved = rec.serverUrl, !saved.isEmpty { return saved }
        return LicenseVerifier.defaultServerUrl
    }

    public func loadAndVerifyLocal(nowDay: UInt16 = LicenseVerifier.currentDay()) {
        var rec = loadRecord() ?? StoredLicenseRecord(highWaterDay: 0)
        serverUrl = resolveServerUrl(rec)
        _ = ensureDeviceId(&rec)
        var dirty = false
        if nowDay > rec.highWaterDay {
            rec.highWaterDay = nowDay
            dirty = true
        }
        guard let rawKey = rec.key, !rawKey.isEmpty else {
            if dirty { try? persist(rec) }
            isActivated = false
            payload = nil
            plan = nil
            error = nil
            return
        }
        switch LicenseVerifier.verify(
            keyStr: rawKey,
            nowDay: nowDay,
            highWaterDay: rec.highWaterDay,
            pubKeyBytes: verifyingKeyBytes
        ) {
        case .valid(let p, let normalized):
            rec.key = normalized
            // Always self-heal durable mirrors so app updates retain activation even if Keychain ACLs change.
            try? persist(rec)
            isActivated = true
            payload = p
            plan = rec.plan ?? "pro"
            error = nil
        case .invalid(let reason):
            if dirty { try? persist(rec) }
            isActivated = false
            payload = nil
            plan = nil
            error = reason
        }
    }

    private func parseActivationInput(_ raw: String) -> (key: String, serverUrl: String?) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("gpp://activate"),
           let comps = URLComponents(string: trimmed),
           let items = comps.queryItems {
            let key = items.first(where: { $0.name == "key" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let srv = items.first(where: { $0.name == "server" })?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !key.isEmpty {
                return (key, (srv?.isEmpty == false) ? srv : nil)
            }
        }
        return (trimmed, nil)
    }

    @MainActor
    public func activate(_ rawKey: String, customServerUrl: String = "", nowDay: UInt16 = LicenseVerifier.currentDay()) async -> Bool {
        isBusy = true
        defer { isBusy = false }

        var rec = loadRecord() ?? StoredLicenseRecord(highWaterDay: 0)
        let parsed = parseActivationInput(rawKey)
        let cleanUrl = customServerUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let effectiveUrl = !cleanUrl.isEmpty ? cleanUrl : (parsed.serverUrl ?? resolveServerUrl(rec))
        rec.serverUrl = effectiveUrl
        serverUrl = effectiveUrl
        let devId = ensureDeviceId(&rec)

        let highWater = max(rec.highWaterDay, nowDay)
        let verified = LicenseVerifier.verify(
            keyStr: parsed.key,
            nowDay: nowDay,
            highWaterDay: highWater,
            pubKeyBytes: verifyingKeyBytes
        )
        guard case .valid(let p, let normalized) = verified else {
            if case .invalid(let reason) = verified { error = reason }
            isActivated = false
            payload = nil
            onActivationChanged?(false)
            return false
        }

        if enableServerRequests,
           let resp = await postServer(baseUrl: effectiveUrl, path: "/api/v1/activate", key: normalized, deviceId: devId) {
            if !resp.ok {
                error = resp.error ?? "License rejected by server"
                isActivated = false
                payload = nil
                onActivationChanged?(false)
                return false
            }
            if let lease = resp.lease, let leaseSig = resp.lease_sig,
               LicenseVerifier.verifyLease(
                leaseBody: lease,
                leaseSigHex: leaseSig,
                expectedLicenseId: p.licenseIdHex,
                expectedDeviceId: devId,
                pubKeyBytes: verifyingKeyBytes
               ) {
                rec.lease = lease
                rec.leaseSig = leaseSig
            }
            rec.plan = resp.plan ?? "pro"
            copiesUsed = resp.copies_used
            maxCopies = resp.max_copies
        } else {
            rec.plan = rec.plan ?? "pro"
        }

        rec.key = normalized
        rec.highWaterDay = highWater
        do {
            try persist(rec)
            isActivated = true
            payload = p
            plan = rec.plan ?? "pro"
            error = nil
            onActivationChanged?(true)
            return true
        } catch let err {
            error = "License save failed: \(err.localizedDescription)"
            isActivated = false
            payload = nil
            return false
        }
    }

    @MainActor
    public func heartbeat() async {
        guard enableServerRequests else { return }
        var rec = loadRecord() ?? StoredLicenseRecord(highWaterDay: 0)
        guard let rawKey = rec.key, !rawKey.isEmpty else { return }
        let devId = ensureDeviceId(&rec)
        let effectiveUrl = resolveServerUrl(rec)
        guard let resp = await postServer(baseUrl: effectiveUrl, path: "/api/v1/heartbeat", key: rawKey, deviceId: devId) else {
            return
        }
        if !resp.ok {
            rec.key = nil
            rec.lease = nil
            rec.leaseSig = nil
            try? persist(rec)
            isActivated = false
            payload = nil
            plan = nil
            error = resp.error ?? "License revoked or suspended by administrator"
            onActivationChanged?(false)
            return
        }
        if case .valid(let p, _) = LicenseVerifier.verify(keyStr: rawKey, pubKeyBytes: verifyingKeyBytes) {
            if let lease = resp.lease, let leaseSig = resp.lease_sig,
               LicenseVerifier.verifyLease(
                leaseBody: lease,
                leaseSigHex: leaseSig,
                expectedLicenseId: p.licenseIdHex,
                expectedDeviceId: devId,
                pubKeyBytes: verifyingKeyBytes
               ) {
                rec.lease = lease
                rec.leaseSig = leaseSig
            }
            rec.plan = resp.plan ?? rec.plan
            try? persist(rec)
            isActivated = true
            payload = p
            plan = rec.plan ?? "pro"
            copiesUsed = resp.copies_used
            maxCopies = resp.max_copies
            error = nil
            onActivationChanged?(true)
        }
    }

    public func deactivate() {
        var rec = loadRecord() ?? StoredLicenseRecord(highWaterDay: 0)
        let effectiveUrl = resolveServerUrl(rec)
        if enableServerRequests, let k = rec.key, let devId = rec.deviceId {
            Task {
                _ = await self.postServer(baseUrl: effectiveUrl, path: "/api/v1/deactivate", key: k, deviceId: devId)
            }
        }
        rec.key = nil
        rec.lease = nil
        rec.leaseSig = nil
        rec.plan = nil
        try? persist(rec)
        isActivated = false
        payload = nil
        plan = nil
        error = nil
        onActivationChanged?(false)
    }

    private func postServer(baseUrl: String, path: String, key: String, deviceId: String) async -> ServerActivateResp? {
        guard let url = URL(string: "\(baseUrl)\(path)") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 8.0)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "key": key,
            "device_id": deviceId,
            "platform": "macos",
            "device_name": Host.current().localizedName ?? "Mac",
            "app_version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.91"
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
        return try? JSONDecoder().decode(ServerActivateResp.self, from: data)
    }

    // MARK: - Durable Multi-Layer Persistence (survives macOS app updates & re-signing)

    private func loadFromFile() -> StoredLicenseRecord? {
        guard let url = storageFileURL,
              let data = try? Data(contentsOf: url) else {
            return nil
        }
        return try? JSONDecoder().decode(StoredLicenseRecord.self, from: data)
    }

    private func loadFromDefaults() -> StoredLicenseRecord? {
        if let data = defaultsSuite.data(forKey: defaultsKey),
           let rec = try? JSONDecoder().decode(StoredLicenseRecord.self, from: data) {
            return rec
        }
        if defaultsSuite !== UserDefaults.standard,
           let data = UserDefaults.standard.data(forKey: defaultsKey),
           let rec = try? JSONDecoder().decode(StoredLicenseRecord.self, from: data) {
            return rec
        }
        return nil
    }

    private func loadFromKeychain() -> StoredLicenseRecord? {
        guard useKeychain else { return nil }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(StoredLicenseRecord.self, from: data)
    }

    private func loadRecord() -> StoredLicenseRecord? {
        // Check update-safe Application Support and UserDefaults first so code-signature changes
        // after an app update never lose activation or trigger Keychain ACL prompts.
        let fileRec = loadFromFile()
        if let fileRec, let key = fileRec.key, !key.isEmpty {
            return fileRec
        }
        let defaultsRec = loadFromDefaults()
        if let defaultsRec, let key = defaultsRec.key, !key.isEmpty {
            return defaultsRec
        }
        // Migrate any pre-update license stored only in Keychain.
        if let keychainRec = loadFromKeychain(), let key = keychainRec.key, !key.isEmpty {
            return keychainRec
        }
        return fileRec ?? defaultsRec
    }

    private func persistToKeychain(_ data: Data) {
        guard useKeychain else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attrsToUpdate: [String: Any] = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, attrsToUpdate as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(addQuery as CFDictionary, nil)
        }
        _ = status
    }

    private func persist(_ rec: StoredLicenseRecord) throws {
        let data = try JSONEncoder().encode(rec)
        var savedSomewhere = false
        var lastFileError: Error?

        if let url = storageFileURL {
            do {
                let dir = url.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                savedSomewhere = true
            } catch {
                lastFileError = error
            }
        }

        defaultsSuite.set(data, forKey: defaultsKey)
        if defaultsSuite !== UserDefaults.standard {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
        savedSomewhere = true

        // Best-effort Keychain mirror (never fail activation if ad-hoc signing blocks Keychain ACL).
        persistToKeychain(data)

        if !savedSomewhere, let lastFileError {
            throw lastFileError
        }
    }
}
#endif
