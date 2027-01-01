#if os(macOS)
import CryptoKit
import Foundation
import IOKit
import Security

public struct LicensePayload: Equatable, Sendable {
    public let version: UInt8
    public let flags: UInt8
    public let licenseIdHex: String
    public let issuedDay: UInt16
    public let expiresDay: UInt16

    public var isLifetime: Bool { expiresDay == 0 }
    public var hasAccentThemes: Bool { (flags & LicenseVerifier.flagAccentThemes) != 0 }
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
    public static let flagIOS: UInt8 = 0x10

    public static let defaultServerUrl: String = {
        if let raw = Bundle.main.object(forInfoDictionaryKey: "GamePadLicenseURL") as? String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !trimmed.isEmpty { return trimmed }
        }
        return ""
    }()

    /// Compiled-in revocation list (12-char lowercase hex license IDs).
    public static let revokedLicenseIds: Set<String> = []

    private static let k2Mask: [UInt8] = [
        0x6d, 0x5a, 0x9e, 0x3b, 0xc1, 0xf4, 0x28, 0x71
    ]

    private static let pubShard: [UInt8] = [
        0x38, 0x7e, 0x6f, 0xd9, 0xa3, 0xa4, 0x3e, 0xe5,
        0x41, 0xb2, 0x49, 0xc5, 0xf1, 0x76, 0xdb, 0x6c,
        0x41, 0xfa, 0x44, 0xf8, 0x03, 0x95, 0x11, 0x08,
        0xd4, 0x83, 0xba, 0x2c, 0xc5, 0xc8, 0x9e, 0x0b
    ]

    private static let licShard: [UInt8] = [
        0xed, 0xe9, 0x7e, 0x26, 0x82, 0x7b, 0x95, 0xe8,
        0x52, 0x12, 0x04, 0x96, 0x36, 0xcb, 0x4a, 0x80,
        0xac, 0x29, 0xe3
    ]

    private static let lseShard: [UInt8] = [
        0x41, 0x4b, 0xce, 0xa4, 0x16, 0xf9, 0x65, 0xaa,
        0x8e, 0x70, 0xf4, 0xf4, 0x22, 0x25, 0x38, 0x3c,
        0xf3, 0xf7, 0x85, 0x00, 0x36
    ]

    private static let clockLock = NSLock()
    private static var bootAnchor: (uptime: TimeInterval, wallUnix: Int64)?
    private static var sessionHighWaterUnix: Int64 = 0

    @inline(never)
    internal static func reconstructPubKey() -> [UInt8] {
        var out = [UInt8](repeating: 0, count: 32)
        for i in 0..<32 {
            let m = UInt8(((i * 37) ^ 0xA5) & 0xFF)
            out[i] = pubShard[i] ^ m ^ k2Mask[i & 7]
        }
        return out
    }

    @inline(never)
    internal static func reconstructLicDomain() -> Data {
        var bytes = [UInt8](repeating: 0, count: 19)
        for i in 0..<19 {
            let m = UInt8(((i * 53) ^ 0xC7) & 0xFF)
            bytes[i] = licShard[i] ^ m ^ k2Mask[i & 7]
        }
        defer {
            for i in 0..<bytes.count { bytes[i] = 0 }
        }
        return Data(bytes)
    }

    @inline(never)
    internal static func reconstructLeaseDomain() -> Data {
        var bytes = [UInt8](repeating: 0, count: 21)
        for i in 0..<21 {
            let m = UInt8(((i * 59) ^ 0x6B) & 0xFF)
            bytes[i] = lseShard[i] ^ m ^ k2Mask[i & 7]
        }
        defer {
            for i in 0..<bytes.count { bytes[i] = 0 }
        }
        return Data(bytes)
    }

    /// Monotonic + high-water clamped unix timestamp to block host clock rollback.
    public static func effectiveNowUnix(
        nowEpochSecs: Int64 = Int64(Date().timeIntervalSince1970),
        highWaterUnix: Int64 = 0
    ) -> Int64 {
        let up = ProcessInfo.processInfo.systemUptime
        clockLock.lock()
        defer { clockLock.unlock() }
        if bootAnchor == nil {
            bootAnchor = (up, nowEpochSecs)
        }
        let anchor = bootAnchor!
        let monoDelta = Int64(max(0, up - anchor.uptime))
        let monoFloor = anchor.wallUnix + monoDelta
        let clamped = max(nowEpochSecs, max(monoFloor, max(highWaterUnix, sessionHighWaterUnix)))
        if clamped > sessionHighWaterUnix {
            sessionHighWaterUnix = clamped
        }
        return clamped
    }

    public static func currentDay(nowEpochSecs: Int64 = Int64(Date().timeIntervalSince1970)) -> UInt16 {
        guard nowEpochSecs > epoch2025Secs else { return 0 }
        let days = (nowEpochSecs - epoch2025Secs) / secsPerDay
        return UInt16(min(days, Int64(UInt16.max)))
    }

    public static func extractKey(from raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("gpp://activate"),
           let comps = URLComponents(string: trimmed),
           let key = comps.queryItems?.first(where: { $0.name == "key" })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !key.isEmpty {
            return key
        }
        return trimmed
    }

    public static func verify(
        keyStr: String,
        nowDay: UInt16 = currentDay(),
        highWaterDay: UInt16 = 0,
        pubKeyBytes: [UInt8]? = nil,
        revokedIds: Set<String> = revokedLicenseIds,
        requiredFlag: UInt8 = flagMacOS
    ) -> LicenseVerificationResult {
        let trimmed = extractKey(from: keyStr)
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

        var keyRaw = pubKeyBytes ?? reconstructPubKey()
        defer {
            for i in 0..<keyRaw.count { keyRaw[i] = 0 }
        }
        guard let pubKey = try? Curve25519.Signing.PublicKey(rawRepresentation: keyRaw) else {
            return .invalid("Internal public key error")
        }
        var domain = reconstructLicDomain()
        var msg = Data(capacity: domain.count + payloadLen)
        msg.append(domain)
        msg.append(contentsOf: raw[0..<payloadLen])
        domain.resetBytes(in: 0..<domain.count)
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

    public static func verifyLeaseClaims(
        leaseBody: String,
        leaseSigHex: String,
        expectedLicenseId: String,
        expectedDeviceId: String,
        nowEpochSecs: Int64 = Int64(Date().timeIntervalSince1970),
        pubKeyBytes: [UInt8]? = nil,
        revokedIds: Set<String> = revokedLicenseIds
    ) -> LeaseClaims? {
        guard let claims = verifyLeaseBearer(
            leaseBody: leaseBody,
            leaseSigHex: leaseSigHex,
            nowEpochSecs: nowEpochSecs,
            pubKeyBytes: pubKeyBytes,
            revokedIds: revokedIds
        ) else { return nil }
        guard claims.licenseIdHex == expectedLicenseId.lowercased(),
              claims.deviceId == expectedDeviceId,
              (claims.flags & Int(flagMacOS)) != 0 else {
            return nil
        }
        return claims
    }

    public static func verifyLease(
        leaseBody: String,
        leaseSigHex: String,
        expectedLicenseId: String,
        expectedDeviceId: String,
        nowEpochSecs: Int64 = Int64(Date().timeIntervalSince1970),
        pubKeyBytes: [UInt8]? = nil,
        revokedIds: Set<String> = revokedLicenseIds
    ) -> Bool {
        verifyLeaseClaims(
            leaseBody: leaseBody,
            leaseSigHex: leaseSigHex,
            expectedLicenseId: expectedLicenseId,
            expectedDeviceId: expectedDeviceId,
            nowEpochSecs: nowEpochSecs,
            pubKeyBytes: pubKeyBytes,
            revokedIds: revokedIds
        ) != nil
    }

    /// Verifies a lease presented by a peer as a bearer token: signature, non-revoked license ID,
    /// `active` status, and strict `nowEpochSecs < leasedUntil` expiry are checked.
    public static func verifyLeaseBearer(
        leaseBody: String,
        leaseSigHex: String,
        nowEpochSecs: Int64 = Int64(Date().timeIntervalSince1970),
        pubKeyBytes: [UInt8]? = nil,
        revokedIds: Set<String> = revokedLicenseIds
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
              nowEpochSecs < leasedUntil,
              let flags = parseFlagsHex(parts[5]),
              let sigData = hexToData(leaseSigHex),
              sigData.count == sigLen
        else { return nil }

        let licId = parts[1].lowercased()
        guard !revokedIds.contains(licId) else { return nil }

        var keyRaw = pubKeyBytes ?? reconstructPubKey()
        defer {
            for i in 0..<keyRaw.count { keyRaw[i] = 0 }
        }
        guard let pubKey = try? Curve25519.Signing.PublicKey(rawRepresentation: keyRaw) else {
            return nil
        }

        var leaseDomain = reconstructLeaseDomain()
        var msg = Data(capacity: leaseDomain.count + leaseBody.utf8.count)
        msg.append(leaseDomain)
        msg.append(Data(leaseBody.utf8))
        leaseDomain.resetBytes(in: 0..<leaseDomain.count)
        guard pubKey.isValidSignature(sigData, for: msg) else { return nil }

        return LeaseClaims(
            licenseIdHex: licId,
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
            if c == "-" || ch.isWhitespace || c == "=" { continue }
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
    var plan: String?
    var highWaterDay: UInt16
    var highWaterUnix: Int64?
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
    @Published public private(set) var hasAccentThemes: Bool = false
    @Published public private(set) var payload: LicensePayload?
    @Published public var error: String?
    @Published public private(set) var serverUrl: String = LicenseVerifier.defaultServerUrl
    @Published public var isBusy: Bool = false
    @Published public private(set) var plan: String?
    @Published public private(set) var copiesUsed: Int?
    @Published public private(set) var maxCopies: Int?
    @Published public var pendingDeepLinkKey: String?

    public var onActivationChanged: ((Bool) -> Void)?

    private let service = "com.gamepad.host.license"
    private let account = "pro-license-v2"
    private let legacyAccount = "pro-license-v1"
    private let legacyDefaultsKey = "com.gamepad.host.license.record.v1"
    private let encryptedDefaultsKey = "com.gamepad.host.license.record.enc.v2"
    private static let envelopeMagic = Data("GPENC2".utf8)
    private static let envelopeAad = Data("gamepad-mac-lic-v2".utf8)

    private let storageFileURL: URL?
    private let defaultsSuite: UserDefaults
    private let useKeychain: Bool
    private let verifyingKeyBytes: [UInt8]?
    private let enableServerRequests: Bool
    private var heartbeatTask: Task<Void, Never>?

    public init(
        storageFileURL: URL? = nil,
        defaults: UserDefaults? = nil,
        useKeychain: Bool = true,
        pubKeyBytes: [UInt8]? = nil,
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

    public func stageDeepLinkURL(_ url: URL) {
        guard url.scheme?.lowercased() == "gpp" else { return }
        let extracted = LicenseVerifier.extractKey(from: url.absoluteString)
        guard !extracted.isEmpty else { return }
        DispatchQueue.main.async {
            self.pendingDeepLinkKey = extracted
        }
    }

    private static func defaultLicenseFileURL() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return base.appendingPathComponent("GamePadHost", isDirectory: true)
            .appendingPathComponent("license.enc")
    }

    private static func legacyPlaintextFileURL() -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return base.appendingPathComponent("GamePadHost", isDirectory: true)
            .appendingPathComponent("license.json")
    }

    private static func hardwarePlatformUUID() -> String {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        guard service != 0 else { return "mac-fallback-platform" }
        defer { IOObjectRelease(service) }
        if let cfProp = IORegistryEntryCreateCFProperty(service, "IOPlatformUUID" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String,
           !cfProp.isEmpty {
            return cfProp
        }
        return "mac-fallback-platform"
    }

    private static func machineVaultKey() -> SymmetricKey {
        let hw = hardwarePlatformUUID()
        let bundle = Bundle.main.bundleIdentifier ?? "com.gamepad.host"
        let ikm = SymmetricKey(data: Data("\(hw)|\(bundle)|gp-mac-vault-v2".utf8))
        return HKDF<SHA256>.deriveKey(
            inputKeyMaterial: ikm,
            salt: Data([0x94, 0x2c, 0x6e, 0xd1, 0x4b, 0x83, 0xf0, 0x19]),
            info: envelopeAad,
            outputByteCount: 32
        )
    }

    private static func sealRecordData(_ plaintext: Data) throws -> Data {
        let box = try ChaChaPoly.seal(plaintext, using: machineVaultKey(), authenticating: envelopeAad)
        var out = Data(capacity: envelopeMagic.count + box.combined.count)
        out.append(envelopeMagic)
        out.append(box.combined)
        return out
    }

    private static func openRecordData(_ blob: Data) -> StoredLicenseRecord? {
        if blob.count > envelopeMagic.count, blob.prefix(envelopeMagic.count) == envelopeMagic {
            let combined = blob.dropFirst(envelopeMagic.count)
            guard let box = try? ChaChaPoly.SealedBox(combined: combined),
                  let pt = try? ChaChaPoly.open(box, using: machineVaultKey(), authenticating: envelopeAad) else {
                return nil
            }
            return try? JSONDecoder().decode(StoredLicenseRecord.self, from: pt)
        }
        return try? JSONDecoder().decode(StoredLicenseRecord.self, from: blob)
    }

    private static func isAllowedServerUrl(_ raw: String) -> Bool {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.lowercased().hasPrefix("https://"), clean.count > "https://".count {
            return true
        }
        #if DEBUG
        if clean.lowercased().hasPrefix("http://127.0.0.1") || clean.lowercased().hasPrefix("http://localhost") {
            return true
        }
        #endif
        return false
    }

    private func resolvePinnedServerUrl() -> String {
        #if DEBUG
        if let env = ProcessInfo.processInfo.environment["GAMEPAD_LICENSE_URL"] {
            let trimmed = env.trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if Self.isAllowedServerUrl(trimmed) {
                return trimmed
            }
        }
        #endif
        let def = LicenseVerifier.defaultServerUrl
        return Self.isAllowedServerUrl(def) ? def : ""
    }

    private func ensureDeviceId(_ rec: inout StoredLicenseRecord) -> String {
        if let id = rec.deviceId, !id.isEmpty { return id }
        let id = "mac-\(UUID().uuidString.lowercased())"
        rec.deviceId = id
        return id
    }

    public func loadAndVerifyLocal(
        nowDay: UInt16? = nil,
        nowEpochSecs: Int64? = nil
    ) {
        var rec = loadRecord() ?? StoredLicenseRecord(highWaterDay: 0, highWaterUnix: 0)
        serverUrl = resolvePinnedServerUrl()
        let devId = ensureDeviceId(&rec)

        let effectiveUnix = LicenseVerifier.effectiveNowUnix(
            nowEpochSecs: nowEpochSecs ?? Int64(Date().timeIntervalSince1970),
            highWaterUnix: rec.highWaterUnix ?? 0
        )
        let effectiveNowDay = nowDay ?? LicenseVerifier.currentDay(nowEpochSecs: effectiveUnix)

        var dirty = false
        if effectiveNowDay > rec.highWaterDay {
            rec.highWaterDay = effectiveNowDay
            dirty = true
        }
        if effectiveUnix > (rec.highWaterUnix ?? 0) {
            rec.highWaterUnix = effectiveUnix
            dirty = true
        }

        guard let rawKey = rec.key, !rawKey.isEmpty else {
            if dirty { try? persist(rec) }
            isActivated = false
            hasAccentThemes = false
            payload = nil
            plan = nil
            error = nil
            return
        }

        switch LicenseVerifier.verify(
            keyStr: rawKey,
            nowDay: effectiveNowDay,
            highWaterDay: rec.highWaterDay,
            pubKeyBytes: verifyingKeyBytes
        ) {
        case .valid(let p, let normalized):
            rec.key = normalized
            if enableServerRequests {
                guard let lease = rec.lease,
                      let leaseSig = rec.leaseSig,
                      let claims = LicenseVerifier.verifyLeaseClaims(
                          leaseBody: lease,
                          leaseSigHex: leaseSig,
                          expectedLicenseId: p.licenseIdHex,
                          expectedDeviceId: devId,
                          nowEpochSecs: effectiveUnix,
                          pubKeyBytes: verifyingKeyBytes
                      ) else {
                    try? persist(rec)
                    isActivated = false
                    hasAccentThemes = false
                    payload = nil
                    plan = nil
                    error = "License lease expired — connect online to verify activation."
                    return
                }
                try? persist(rec)
                isActivated = true
                hasAccentThemes = p.hasAccentThemes && ((claims.flags & Int(LicenseVerifier.flagAccentThemes)) != 0)
                payload = p
                plan = rec.plan ?? "pro"
                error = nil
            } else {
                try? persist(rec)
                isActivated = true
                hasAccentThemes = p.hasAccentThemes
                payload = p
                plan = rec.plan ?? "pro"
                error = nil
            }
        case .invalid(let reason):
            if dirty { try? persist(rec) }
            isActivated = false
            hasAccentThemes = false
            payload = nil
            plan = nil
            error = reason
        }
    }

    @MainActor
    public func activate(
        _ rawKey: String,
        customServerUrl: String = "",
        nowDay: UInt16? = nil
    ) async -> Bool {
        isBusy = true
        defer { isBusy = false }

        var rec = loadRecord() ?? StoredLicenseRecord(highWaterDay: 0, highWaterUnix: 0)
        let extractedKey = LicenseVerifier.extractKey(from: rawKey)
        var effectiveUrl = resolvePinnedServerUrl()
        #if DEBUG
        let cleanCustom = customServerUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if Self.isAllowedServerUrl(cleanCustom) {
            effectiveUrl = cleanCustom
        }
        #endif
        serverUrl = effectiveUrl
        let devId = ensureDeviceId(&rec)

        let nowUnix = LicenseVerifier.effectiveNowUnix(highWaterUnix: rec.highWaterUnix ?? 0)
        let resolvedNowDay = nowDay ?? LicenseVerifier.currentDay(nowEpochSecs: nowUnix)
        let highWater = max(rec.highWaterDay, resolvedNowDay)
        let verified = LicenseVerifier.verify(
            keyStr: extractedKey,
            nowDay: resolvedNowDay,
            highWaterDay: highWater,
            pubKeyBytes: verifyingKeyBytes
        )
        guard case .valid(let p, let normalized) = verified else {
            if case .invalid(let reason) = verified { error = reason }
            isActivated = false
            hasAccentThemes = false
            payload = nil
            onActivationChanged?(false)
            return false
        }

        var accentGranted = p.hasAccentThemes
        if enableServerRequests {
            guard !effectiveUrl.isEmpty else {
                error = "License server is not configured in this build"
                isActivated = false
                hasAccentThemes = false
                payload = nil
                onActivationChanged?(false)
                return false
            }
            guard let resp = await postServer(baseUrl: effectiveUrl, path: "/api/v1/activate", key: normalized, deviceId: devId) else {
                error = "Cannot reach license server — internet connection required for activation"
                isActivated = false
                hasAccentThemes = false
                payload = nil
                onActivationChanged?(false)
                return false
            }
            if !resp.ok {
                error = resp.error ?? "License rejected by server"
                isActivated = false
                hasAccentThemes = false
                payload = nil
                onActivationChanged?(false)
                return false
            }
            let verifyUnix = LicenseVerifier.effectiveNowUnix(highWaterUnix: rec.highWaterUnix ?? 0)
            guard let lease = resp.lease,
                  let leaseSig = resp.lease_sig,
                  let claims = LicenseVerifier.verifyLeaseClaims(
                      leaseBody: lease,
                      leaseSigHex: leaseSig,
                      expectedLicenseId: p.licenseIdHex,
                      expectedDeviceId: devId,
                      nowEpochSecs: verifyUnix,
                      pubKeyBytes: verifyingKeyBytes
                  ) else {
                error = "Invalid server lease signature"
                isActivated = false
                hasAccentThemes = false
                payload = nil
                onActivationChanged?(false)
                return false
            }
            rec.lease = lease
            rec.leaseSig = leaseSig
            rec.plan = resp.plan ?? "pro"
            rec.highWaterUnix = max(rec.highWaterUnix ?? 0, verifyUnix)
            copiesUsed = resp.copies_used
            maxCopies = resp.max_copies
            accentGranted = p.hasAccentThemes && ((claims.flags & Int(LicenseVerifier.flagAccentThemes)) != 0)
        } else {
            rec.plan = rec.plan ?? "pro"
            rec.highWaterUnix = max(rec.highWaterUnix ?? 0, nowUnix)
        }

        rec.key = normalized
        rec.highWaterDay = highWater
        do {
            try persist(rec)
            isActivated = true
            hasAccentThemes = accentGranted
            payload = p
            plan = rec.plan ?? "pro"
            error = nil
            onActivationChanged?(true)
            return true
        } catch let err {
            error = "License save failed: \(err.localizedDescription)"
            isActivated = false
            hasAccentThemes = false
            payload = nil
            return false
        }
    }

    @MainActor
    public func heartbeat() async {
        guard enableServerRequests else { return }
        var rec = loadRecord() ?? StoredLicenseRecord(highWaterDay: 0, highWaterUnix: 0)
        guard let rawKey = rec.key, !rawKey.isEmpty else { return }
        let devId = ensureDeviceId(&rec)
        let effectiveUrl = resolvePinnedServerUrl()
        guard !effectiveUrl.isEmpty else {
            loadAndVerifyLocal()
            return
        }
        guard let resp = await postServer(baseUrl: effectiveUrl, path: "/api/v1/heartbeat", key: rawKey, deviceId: devId) else {
            let prev = isActivated
            loadAndVerifyLocal()
            if prev != isActivated {
                onActivationChanged?(isActivated)
            }
            return
        }
        if !resp.ok {
            rec.key = nil
            rec.lease = nil
            rec.leaseSig = nil
            try? persist(rec)
            isActivated = false
            hasAccentThemes = false
            payload = nil
            plan = nil
            error = resp.error ?? "License revoked or suspended by administrator"
            onActivationChanged?(false)
            return
        }
        let verifyUnix = LicenseVerifier.effectiveNowUnix(highWaterUnix: rec.highWaterUnix ?? 0)
        let nowDay = LicenseVerifier.currentDay(nowEpochSecs: verifyUnix)
        let highWaterDay = max(rec.highWaterDay, nowDay)
        if case .valid(let p, _) = LicenseVerifier.verify(
            keyStr: rawKey,
            nowDay: nowDay,
            highWaterDay: highWaterDay,
            pubKeyBytes: verifyingKeyBytes
        ),
        let lease = resp.lease,
        let leaseSig = resp.lease_sig,
        let claims = LicenseVerifier.verifyLeaseClaims(
            leaseBody: lease,
            leaseSigHex: leaseSig,
            expectedLicenseId: p.licenseIdHex,
            expectedDeviceId: devId,
            nowEpochSecs: verifyUnix,
            pubKeyBytes: verifyingKeyBytes
        ) {
            rec.lease = lease
            rec.leaseSig = leaseSig
            rec.plan = resp.plan ?? rec.plan
            rec.highWaterDay = highWaterDay
            rec.highWaterUnix = verifyUnix
            try? persist(rec)
            isActivated = true
            hasAccentThemes = p.hasAccentThemes && ((claims.flags & Int(LicenseVerifier.flagAccentThemes)) != 0)
            payload = p
            plan = rec.plan ?? "pro"
            copiesUsed = resp.copies_used
            maxCopies = resp.max_copies
            error = nil
            onActivationChanged?(true)
        } else {
            let prev = isActivated
            loadAndVerifyLocal()
            if prev != isActivated {
                onActivationChanged?(isActivated)
            }
        }
    }

    public func deactivate() {
        var rec = loadRecord() ?? StoredLicenseRecord(highWaterDay: 0, highWaterUnix: 0)
        let effectiveUrl = resolvePinnedServerUrl()
        if enableServerRequests, !effectiveUrl.isEmpty, let k = rec.key, let devId = rec.deviceId {
            Task {
                _ = await self.postServer(baseUrl: effectiveUrl, path: "/api/v1/deactivate", key: k, deviceId: devId)
            }
        }
        rec.key = nil
        rec.lease = nil
        rec.leaseSig = nil
        rec.plan = nil
        rec.highWaterUnix = max(rec.highWaterUnix ?? 0, LicenseVerifier.effectiveNowUnix(highWaterUnix: rec.highWaterUnix ?? 0))
        try? persist(rec)
        isActivated = false
        hasAccentThemes = false
        payload = nil
        plan = nil
        error = nil
        onActivationChanged?(false)
    }

    private static func hardwareModel() -> String {
        var size: size_t = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &buffer, &size, nil, 0) == 0 else { return "" }
        return String(cString: buffer)
    }

    private static func cpuArch() -> String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return ""
        #endif
    }

    private func postServer(baseUrl: String, path: String, key: String, deviceId: String) async -> ServerActivateResp? {
        guard Self.isAllowedServerUrl(baseUrl), let url = URL(string: "\(baseUrl)\(path)") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 8.0)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "key": key,
            "device_id": deviceId,
            "platform": "macos",
            "device_name": Host.current().localizedName ?? "Mac",
            "device_model": Self.hardwareModel(),
            "os_version": "macOS \(ProcessInfo.processInfo.operatingSystemVersionString)",
            "arch": Self.cpuArch(),
            "app_version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.91"
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
        return try? JSONDecoder().decode(ServerActivateResp.self, from: data)
    }

    // MARK: - Machine-Bound Encrypted Persistence (survives macOS app updates & re-signing)

    private func loadFromFile() -> StoredLicenseRecord? {
        if let url = storageFileURL,
           let data = try? Data(contentsOf: url),
           let rec = Self.openRecordData(data) {
            return rec
        }
        // Migrate and delete legacy plaintext license.json if using default path
        if storageFileURL == Self.defaultLicenseFileURL(),
           let legacyURL = Self.legacyPlaintextFileURL(),
           let legacyData = try? Data(contentsOf: legacyURL),
           let migrated = Self.openRecordData(legacyData) {
            try? FileManager.default.removeItem(at: legacyURL)
            return migrated
        }
        return nil
    }

    private func loadFromDefaults() -> StoredLicenseRecord? {
        if let data = defaultsSuite.data(forKey: encryptedDefaultsKey),
           let rec = Self.openRecordData(data) {
            return rec
        }
        if defaultsSuite !== UserDefaults.standard,
           let data = UserDefaults.standard.data(forKey: encryptedDefaultsKey),
           let rec = Self.openRecordData(data) {
            return rec
        }
        // One-time migration from legacy plaintext defaults
        if let legacyData = defaultsSuite.data(forKey: legacyDefaultsKey),
           let rec = Self.openRecordData(legacyData) {
            defaultsSuite.removeObject(forKey: legacyDefaultsKey)
            return rec
        }
        if defaultsSuite !== UserDefaults.standard,
           let legacyData = UserDefaults.standard.data(forKey: legacyDefaultsKey),
           let rec = Self.openRecordData(legacyData) {
            UserDefaults.standard.removeObject(forKey: legacyDefaultsKey)
            return rec
        }
        return nil
    }

    private func loadFromKeychain(acct: String) -> StoredLicenseRecord? {
        guard useKeychain else { return nil }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: acct,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return Self.openRecordData(data)
    }

    private func deleteKeychainAccount(_ acct: String) {
        guard useKeychain else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: acct
        ]
        SecItemDelete(query as CFDictionary)
    }

    private func scrubLegacyPlaintextArtifacts() {
        defaultsSuite.removeObject(forKey: legacyDefaultsKey)
        if defaultsSuite !== UserDefaults.standard {
            UserDefaults.standard.removeObject(forKey: legacyDefaultsKey)
        }
        if storageFileURL == Self.defaultLicenseFileURL(),
           let legacyURL = Self.legacyPlaintextFileURL() {
            try? FileManager.default.removeItem(at: legacyURL)
        }
        deleteKeychainAccount(legacyAccount)
    }

    private func loadRecord() -> StoredLicenseRecord? {
        let fileRec = loadFromFile()
        if let fileRec, let key = fileRec.key, !key.isEmpty {
            scrubLegacyPlaintextArtifacts()
            return fileRec
        }
        let defaultsRec = loadFromDefaults()
        if let defaultsRec, let key = defaultsRec.key, !key.isEmpty {
            scrubLegacyPlaintextArtifacts()
            return defaultsRec
        }
        if let kcRec = loadFromKeychain(acct: account) ?? loadFromKeychain(acct: legacyAccount),
           let key = kcRec.key, !key.isEmpty {
            scrubLegacyPlaintextArtifacts()
            return kcRec
        }
        scrubLegacyPlaintextArtifacts()
        return fileRec ?? defaultsRec
    }

    private func persistToKeychain(_ sealedData: Data) {
        guard useKeychain else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attrsToUpdate: [String: Any] = [kSecValueData as String: sealedData]
        var status = SecItemUpdate(query as CFDictionary, attrsToUpdate as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = sealedData
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(addQuery as CFDictionary, nil)
        }
        _ = status
    }

    private func persist(_ rec: StoredLicenseRecord) throws {
        let rawJson = try JSONEncoder().encode(rec)
        let sealed = try Self.sealRecordData(rawJson)
        var savedSomewhere = false
        var lastFileError: Error?

        if let url = storageFileURL {
            do {
                let dir = url.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try sealed.write(to: url, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                savedSomewhere = true
            } catch {
                lastFileError = error
            }
        }

        defaultsSuite.set(sealed, forKey: encryptedDefaultsKey)
        if defaultsSuite !== UserDefaults.standard {
            UserDefaults.standard.set(sealed, forKey: encryptedDefaultsKey)
        }
        savedSomewhere = true

        persistToKeychain(sealed)
        scrubLegacyPlaintextArtifacts()

        if !savedSomewhere, let lastFileError {
            throw lastFileError
        }
    }
}
#endif
