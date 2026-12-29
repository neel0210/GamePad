import CryptoKit
import Foundation

public struct LicensePayload: Equatable, Sendable {
    public let version: Int
    public let flags: Int
    public let licenseIdHex: String
    public let issuedDay: Int
    public let expiresDay: Int

    public var isLifetime: Bool { expiresDay == 0 }
    public var hasAccentThemes: Bool { (flags & LicenseVerifier.flagAccentThemes) != 0 }
}

public enum LicenseResult: Equatable, Sendable {
    case valid(LicensePayload, rawKey: String)
    case invalid(reason: String)
}

/// Fields of a verified server lease:
/// `LEASE1|<license_id_hex>|<device_id>|<status>|<leased_until_unix>|<flags_hex>`.
/// Only `active`, unexpired leases produce claims.
public struct LeaseClaims: Equatable, Sendable {
    public let licenseIdHex: String
    public let deviceId: String
    public let leasedUntilUnix: Int64
    public let flags: Int

    public init(licenseIdHex: String, deviceId: String, leasedUntilUnix: Int64, flags: Int) {
        self.licenseIdHex = licenseIdHex
        self.deviceId = deviceId
        self.leasedUntilUnix = leasedUntilUnix
        self.flags = flags
    }
}

/// A lease body plus its hex Ed25519 signature, as issued by the server.
public struct SignedLease: Equatable, Sendable {
    public let body: String
    public let sigHex: String

    public init(body: String, sigHex: String) {
        self.body = body
        self.sigHex = sigHex
    }
}

/// Ed25519 GPP1 license & LEASE1 verifier matching Windows, macOS, and Android.
/// Verifying key and domain tags are reconstructed at runtime from XOR-masked shards.
public enum LicenseVerifier {
    public static let licenseVersion = 0x01
    private static let payloadLen = 12
    private static let sigLen = 64
    private static let blobLen = 78

    public static let epoch2025Secs: Int64 = 1_735_689_600
    public static let secsPerDay: Int64 = 86_400

    public static let flagWindows = 0x01
    public static let flagMacOS = 0x02
    public static let flagAndroid = 0x04
    public static let flagAccentThemes = 0x08
    public static let flagIOS = 0x10
    /// Existing multi-platform GPP1 keys carry `0x04` (mobile) within `0x0F`; dedicated iOS keys may set `0x10`.
    public static let flagMobileOrIOS = flagAndroid | flagIOS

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
    internal static func reconstructPubKey() -> Data {
        var bytes = [UInt8](repeating: 0, count: 32)
        for i in 0..<32 {
            let m = UInt8(((i * 37) ^ 0xA5) & 0xFF)
            bytes[i] = pubShard[i] ^ m ^ k2Mask[i & 7]
        }
        defer {
            for i in 0..<bytes.count { bytes[i] = 0 }
        }
        return Data(bytes)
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

    /// Monotonic + high-water clamped unix timestamp to block local clock rollback.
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

    public static func currentDay(nowEpochSecs: Int64 = Int64(Date().timeIntervalSince1970)) -> Int {
        guard nowEpochSecs > epoch2025Secs else { return 0 }
        return Int(min(65535, (nowEpochSecs - epoch2025Secs) / secsPerDay))
    }

    /// Extracts ONLY the `key` parameter from a `gpp://activate?key=...` URI.
    /// Any `server=` query override is ignored to prevent activation redirection.
    public static func extractKey(from rawInput: String) -> String {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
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
        nowDay: Int = currentDay(),
        highWaterDay: Int = 0,
        pubKeyHex: String? = nil,
        revokedIds: Set<String> = revokedLicenseIds,
        requiredFlags: Int = flagMobileOrIOS
    ) -> LicenseResult {
        let trimmed = extractKey(from: keyStr)
        let upper = trimmed.uppercased()
        let body: String
        if upper.hasPrefix("GPP1-") {
            body = String(upper.dropFirst(5))
        } else if upper.hasPrefix("GPP1") {
            body = String(upper.dropFirst(4))
        } else {
            return .invalid(reason: "License key must start with GPP1-")
        }

        guard let raw = base32Decode(body), raw.count == blobLen else {
            return .invalid(reason: "Invalid license key format or length")
        }

        let expectedCrc = (UInt16(raw[76]) << 8) | UInt16(raw[77])
        let actualCrc = crc16Ccitt(raw.prefix(76))
        guard expectedCrc == actualCrc else {
            return .invalid(reason: "Checksum mismatch — check for typos")
        }

        let version = Int(raw[0])
        guard version == licenseVersion else {
            return .invalid(reason: "Unsupported license version (\(version))")
        }

        let flags = Int(raw[1])
        if requiredFlags != 0 && (flags & requiredFlags) == 0 {
            return .invalid(reason: "License key is not valid for iOS or iPadOS")
        }

        let licenseIdHex = Data(raw[2..<8]).hexEncodedString().lowercased()
        if revokedIds.contains(licenseIdHex) {
            return .invalid(reason: "This license key has been revoked")
        }

        let issuedDay = (Int(raw[8]) << 8) | Int(raw[9])
        let expiresDay = (Int(raw[10]) << 8) | Int(raw[11])

        let effectiveDay = max(nowDay, highWaterDay)
        if expiresDay != 0 && effectiveDay > expiresDay {
            return .invalid(reason: "License key has expired")
        }
        if nowDay + 2 < issuedDay {
            return .invalid(reason: "Device clock is behind issue date")
        }

        let keyData: Data
        if let pubKeyHex {
            guard let parsed = Data(hexString: pubKeyHex) else {
                return .invalid(reason: "Invalid verifying key")
            }
            keyData = parsed
        } else {
            keyData = reconstructPubKey()
        }
        guard let pubKey = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData) else {
            return .invalid(reason: "Invalid verifying key")
        }

        var domain = reconstructLicDomain()
        var msg = Data(capacity: domain.count + payloadLen)
        msg.append(domain)
        msg.append(raw.prefix(payloadLen))
        domain.resetBytes(in: 0..<domain.count)

        let sig = Data(raw[payloadLen..<(payloadLen + sigLen)])
        guard pubKey.isValidSignature(sig, for: msg) else {
            return .invalid(reason: "Invalid license signature")
        }

        return .valid(
            LicensePayload(
                version: version,
                flags: flags,
                licenseIdHex: licenseIdHex,
                issuedDay: issuedDay,
                expiresDay: expiresDay
            ),
            rawKey: upper
        )
    }

    /// Verifies a server lease as a bearer token: signature, non-revoked license ID,
    /// `active` status, and strict `nowEpochSecs < leasedUntil` expiry are checked.
    public static func verifyLeaseBearer(
        leaseBody: String,
        leaseSigHex: String,
        nowEpochSecs: Int64 = Int64(Date().timeIntervalSince1970),
        pubKeyHex: String? = nil,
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
              let sigData = Data(hexString: leaseSigHex),
              sigData.count == sigLen
        else { return nil }

        let licId = parts[1].lowercased()
        guard !revokedIds.contains(licId) else { return nil }

        let keyData: Data
        if let pubKeyHex {
            guard let parsed = Data(hexString: pubKeyHex) else { return nil }
            keyData = parsed
        } else {
            keyData = reconstructPubKey()
        }
        guard let pubKey = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData) else {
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

    /// Lease check for the device the lease was issued to: bearer verification
    /// plus license/device ID match and mobile/iOS flag check.
    public static func verifyLease(
        leaseBody: String,
        leaseSigHex: String,
        expectedLicenseId: String,
        expectedDeviceId: String,
        nowEpochSecs: Int64 = Int64(Date().timeIntervalSince1970),
        pubKeyHex: String? = nil,
        revokedIds: Set<String> = revokedLicenseIds
    ) -> Bool {
        guard let claims = verifyLeaseBearer(
            leaseBody: leaseBody,
            leaseSigHex: leaseSigHex,
            nowEpochSecs: nowEpochSecs,
            pubKeyHex: pubKeyHex,
            revokedIds: revokedIds
        ) else { return false }
        return claims.licenseIdHex == expectedLicenseId.lowercased()
            && claims.deviceId == expectedDeviceId
            && (claims.flags & flagMobileOrIOS) != 0
    }

    private static func parseFlagsHex(_ raw: String) -> Int? {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if s.lowercased().hasPrefix("0x") {
            s = String(s.dropFirst(2))
        }
        guard !s.isEmpty, s.count <= 8, s.allSatisfy({ $0.isHexDigit }) else { return nil }
        return Int(s, radix: 16)
    }

    private static func crc16Ccitt(_ data: Data.SubSequence) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for b in data {
            crc ^= UInt16(b) << 8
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

    /// Crockford Base32 decoder matching Windows (host-rs), macOS (GamePadHost), and Android.
    private static func base32Decode(_ input: String) -> Data? {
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
        return Data(out)
    }
}
