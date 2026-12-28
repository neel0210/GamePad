import CryptoKit
import Foundation

public struct LicensePayload: Equatable, Sendable {
    public let version: Int
    public let flags: Int
    public let licenseIdHex: String
    public let issuedDay: Int
    public let expiresDay: Int

    public var isLifetime: Bool { expiresDay == 0 }
    public var hasPokemonThemes: Bool { (flags & LicenseVerifier.flagPokemonThemes) != 0 }
}

public enum LicenseResult: Equatable, Sendable {
    case valid(LicensePayload, rawKey: String)
    case invalid(reason: String)
}

/// Offline Ed25519 GPP1 license key verifier matching Windows, macOS, and Android.
public enum LicenseVerifier {
    private static let domain = Data("GAMEPAD-PRO-LIC-V1\u{00}".utf8)
    public static let licenseVersion = 0x01
    private static let payloadLen = 12
    private static let sigLen = 64
    private static let blobLen = 78

    public static let epoch2025Secs: Int64 = 1_735_689_600
    public static let secsPerDay: Int64 = 86_400

    public static let flagWindows = 0x01
    public static let flagMacOS = 0x02
    public static let flagAndroid = 0x04
    public static let flagPokemonThemes = 0x08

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
