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

/// Offline Ed25519 GPP1 license key verifier matching Windows, macOS, and Android.
public enum LicenseVerifier {
    private static let domain = Data("GAMEPAD-PRO-LIC-V1\u{00}".utf8)
    private static let leaseDomain = Data("GAMEPAD-PRO-LEASE-V1\u{00}".utf8)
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

    public static let licensePubKeyHex =
        "179236732984b39ea4788faf0822b2f24f389b2fd42b1974dd3992062c63adde"

    public static func currentDay(nowEpochSecs: Int64 = Int64(Date().timeIntervalSince1970)) -> Int {
        guard nowEpochSecs > epoch2025Secs else { return 0 }
        return Int(min(65535, (nowEpochSecs - epoch2025Secs) / secsPerDay))
    }

    /// Extracts a GPP1 license key from either a raw key string or a `gpp://activate?key=...` URI.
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
        pubKeyHex: String = licensePubKeyHex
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
        let licenseIdHex = Data(raw[2..<8]).hexEncodedString()
        let issuedDay = (Int(raw[8]) << 8) | Int(raw[9])
        let expiresDay = (Int(raw[10]) << 8) | Int(raw[11])

        let effectiveDay = max(nowDay, highWaterDay)
        if expiresDay != 0 && effectiveDay > expiresDay {
            return .invalid(reason: "License key has expired")
        }
        if nowDay + 2 < issuedDay {
            return .invalid(reason: "Device clock is behind issue date")
        }

        guard let pubKeyBytes = Data(hexString: pubKeyHex),
              let pubKey = try? Curve25519.Signing.PublicKey(rawRepresentation: pubKeyBytes) else {
            return .invalid(reason: "Invalid verifying key")
        }
        var msg = Data()
        msg.append(domain)
        msg.append(raw.prefix(payloadLen))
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

    /// Verifies a server lease as a bearer token: signature, `active`
    /// status, and expiry are checked, and the license/device ids are
    /// taken from the signed body itself. A host receiving a lease from a
    /// peer has no expected ids to compare against — the peer's pairing
    /// device id is a different identifier from the lease device id — so
    /// possession of a valid, unexpired lease is the credential. The
    /// short server-side TTL (refreshed by heartbeat) bounds how long a
    /// copied lease stays usable and how quickly revocation takes effect.
    public static func verifyLeaseBearer(
        leaseBody: String,
        leaseSigHex: String,
        nowEpochSecs: Int64 = Int64(Date().timeIntervalSince1970),
        pubKeyHex: String = licensePubKeyHex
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
              let sigData = Data(hexString: leaseSigHex),
              sigData.count == sigLen,
              let pubKeyBytes = Data(hexString: pubKeyHex),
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

    /// Lease check for the device the lease was issued to: bearer
    /// verification plus license/device id match, mirroring the macOS
    /// host and Android verifiers.
    public static func verifyLease(
        leaseBody: String,
        leaseSigHex: String,
        expectedLicenseId: String,
        expectedDeviceId: String,
        nowEpochSecs: Int64 = Int64(Date().timeIntervalSince1970),
        pubKeyHex: String = licensePubKeyHex
    ) -> Bool {
        guard let claims = verifyLeaseBearer(
            leaseBody: leaseBody,
            leaseSigHex: leaseSigHex,
            nowEpochSecs: nowEpochSecs,
            pubKeyHex: pubKeyHex
        ) else { return false }
        return claims.licenseIdHex == expectedLicenseId.lowercased()
            && claims.deviceId == expectedDeviceId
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
