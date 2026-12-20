import Foundation

public struct QrPairingPayload: Equatable, Sendable {
    public let name: String
    public let host: String
    public let port: UInt16
    public let secretHex: String
}

public enum QrPairingParser {
    private static let hex128Regex = try! NSRegularExpression(pattern: "^[0-9a-fA-F]{32}$")

    public static func parse(_ raw: String) -> QrPairingPayload? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "gamepad",
              components.host?.lowercased() == "pair",
              let items = components.queryItems else {
            return nil
        }
        var params: [String: String] = [:]
        for item in items {
            if let value = item.value {
                params[item.name] = value
            }
        }
        guard params["v"] == "2",
              let secretRaw = params["secret"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              hex128Regex.firstMatch(in: secretRaw, range: NSRange(location: 0, length: secretRaw.utf16.count)) != nil,
              let host = params["host"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !host.isEmpty,
              isPrivateOrLinkLocalHost(host),
              let portStr = params["port"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              let portInt = Int(portStr),
              (1...65535).contains(portInt) else {
            return nil
        }
        return QrPairingPayload(
            name: sanitizeName(params["name"]),
            host: host,
            port: UInt16(portInt),
            secretHex: secretRaw.lowercased()
        )
    }

    public static func sanitizeName(_ raw: String?) -> String {
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return "Host"
        }
        let clean = String(raw.unicodeScalars.filter { scalar in
            !CharacterSet.controlCharacters.contains(scalar)
                && scalar.value != 0x1B
                && !(0x202A...0x202E).contains(scalar.value)
                && !(0x2066...0x2069).contains(scalar.value)
                && scalar.value != 0x200E
                && scalar.value != 0x200F
                && scalar.value != 0xFEFF
        }).trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? "Host" : String(clean.prefix(48))
    }

    public static func isPrivateOrLinkLocalHost(_ host: String) -> Bool {
        let h = host.trimmingCharacters(in: CharacterSet(charactersIn: "[] \t\r\n")).lowercased()
        let v4 = h.split(separator: ".", omittingEmptySubsequences: false)
        if v4.count == 4 && v4.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) {
            // Reject non-canonical leading zeros
            if v4.contains(where: { $0.count > 1 && $0.hasPrefix("0") }) { return false }
            let octets = v4.compactMap { Int($0) }
            guard octets.count == 4, octets.allSatisfy({ (0...255).contains($0) }) else { return false }
            let a = octets[0], b = octets[1]
            return a == 10
                || (a == 172 && (16...31).contains(b))
                || (a == 192 && b == 168)
                || (a == 169 && b == 254)
        }
        if h.contains(":") {
            if h.hasPrefix("::ffff:") {
                return isPrivateOrLinkLocalHost(String(h.dropFirst("::ffff:".count)))
            }
            guard let firstPart = h.split(separator: ":").first,
                  let first = UInt16(firstPart, radix: 16) else { return false }
            return (first & 0xFE00) == 0xFC00 || (first & 0xFFC0) == 0xFE80
        }
        return false
    }

    public static func isValidIpOrHost(_ input: String) -> Bool {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 253 else { return false }
        let ipv4 = try! NSRegularExpression(pattern: "^((25[0-5]|2[0-4]\\d|[01]?\\d\\d?)\\.){3}(25[0-5]|2[0-4]\\d|[01]?\\d\\d?)$")
        let hostname = try! NSRegularExpression(pattern: "^[a-zA-Z0-9.-]{1,253}$")
        let range = NSRange(location: 0, length: trimmed.utf16.count)
        return ipv4.firstMatch(in: trimmed, range: range) != nil
            || hostname.firstMatch(in: trimmed, range: range) != nil
    }
}
