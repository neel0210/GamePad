import Combine
import Darwin
import Foundation
import Network

public struct DiscoveredHost: Identifiable, Equatable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var address: String
    public var port: Int

    public init(id: String, name: String, address: String, port: Int) {
        self.id = id
        self.name = name
        self.address = address
        self.port = port
    }

    public init(name: String, address: String, port: Int) {
        self.init(id: "wifi:\(address):\(port)", name: name, address: address, port: port)
    }
}

public struct QrPairingPayload: Equatable, Sendable {
    public var name: String
    public var host: String
    public var port: Int
    public var secretHex: String
}

/// Pairing QR parsing with the same validation as the Android
/// `QrPairingParser`: a scanned code is untrusted input, so the host must be
/// a private/link-local IP literal and the port must be present and valid.
public enum QrPairingParser {
    public static func parse(_ raw: String) -> QrPairingPayload? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let components = URLComponents(string: trimmed),
              components.scheme == "gamepad",
              components.host == "pair" else {
            return nil
        }
        var params: [String: String] = [:]
        for item in components.queryItems ?? [] {
            params[item.name] = item.value ?? ""
        }
        guard params["v"] == "2" else { return nil }
        guard let secretHex = params["secret"]?.trimmingCharacters(in: .whitespaces),
              secretHex.count == 32,
              secretHex.allSatisfy({ $0.isHexDigit }) else {
            return nil
        }
        guard let host = params["host"]?.trimmingCharacters(in: .whitespaces),
              !host.isEmpty,
              isPrivateOrLinkLocalHost(host) else {
            return nil
        }
        guard let portText = params["port"]?.trimmingCharacters(in: .whitespaces),
              let port = Int(portText),
              (1...65535).contains(port) else {
            return nil
        }
        var normalizedHost = host
        if normalizedHost.hasPrefix("[") && normalizedHost.hasSuffix("]") {
            normalizedHost = String(normalizedHost.dropFirst().dropLast())
        }
        return QrPairingPayload(
            name: sanitizeName(params["name"]),
            host: normalizedHost,
            port: port,
            secretHex: secretHex.lowercased()
        )
    }

    /// Strips control/bidi-override characters and caps at 48 characters.
    public static func sanitizeName(_ raw: String?) -> String {
        guard let raw, !raw.trimmingCharacters(in: .whitespaces).isEmpty else { return "Host" }
        let blocked: Set<UnicodeScalar> = [
            "\u{001B}", "\u{200E}", "\u{200F}", "\u{FEFF}",
            "\u{202A}", "\u{202B}", "\u{202C}", "\u{202D}", "\u{202E}",
            "\u{2066}", "\u{2067}", "\u{2068}", "\u{2069}"
        ]
        let clean = String(raw.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && !blocked.contains($0)
        }).trimmingCharacters(in: .whitespaces)
        let capped = String(clean.prefix(48)).trimmingCharacters(in: .whitespaces)
        return capped.isEmpty ? "Host" : capped
    }

    public static func isPrivateOrLinkLocalHost(_ host: String) -> Bool {
        var h = host.trimmingCharacters(in: .whitespaces).lowercased()
        if h.hasPrefix("[") && h.hasSuffix("]") {
            h = String(h.dropFirst().dropLast())
        }
        let v4 = h.split(separator: ".", omittingEmptySubsequences: false)
        if v4.count == 4 && v4.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isNumber } }) {
            var octets: [Int] = []
            for part in v4 {
                // Reject non-canonical leading zeros some parsers read as octal.
                if part.count > 1 && part.hasPrefix("0") { return false }
                guard let value = Int(part), (0...255).contains(value) else { return false }
                octets.append(value)
            }
            let a = octets[0]
            let b = octets[1]
            return a == 10
                || (a == 172 && (16...31).contains(b))
                || (a == 192 && b == 168)
                || (a == 169 && b == 254)
        }
        if h.contains(":") {
            var addr = in6_addr()
            guard inet_pton(AF_INET6, h, &addr) == 1 else { return false }
            let first = withUnsafeBytes(of: addr) { bytes in
                (UInt16(bytes[0]) << 8) | UInt16(bytes[1])
            }
            return (first & 0xFE00) == 0xFC00 || (first & 0xFFC0) == 0xFE80
        }
        return false
    }

    public static func isValidIpOrHost(_ input: String) -> Bool {
        let trimmed = input.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.count <= 253 else { return false }
        return trimmed.allSatisfy {
            $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-" || $0 == ":")
        }
    }
}

/// Bonjour discovery for `_gamepad._tcp` plus a bounded subnet probe,
/// mirroring the Android `HostDiscoveryManager`. The subnet probe runs only
/// on an explicit rescan so the app does not sweep the LAN on every launch.
@MainActor
public final class HostDiscoveryManager: NSObject, ObservableObject {
    @Published public private(set) var hosts: [DiscoveredHost] = []
    @Published public private(set) var localWifiIp: String?
    @Published public private(set) var isScanning = false
    @Published public private(set) var discoveryError: String?

    private var browser: NetServiceBrowser?
    private var resolving: [NetService] = []
    private var probeTask: Task<Void, Never>?
    private var generation = 0

    public override init() {
        super.init()
    }

    public func startDiscovery() {
        localWifiIp = Self.localWifiIPv4()
        guard browser == nil else { return }
        let browser = NetServiceBrowser()
        browser.delegate = self
        browser.searchForServices(
            ofType: ProtocolConstants.bonjourServiceType,
            inDomain: "local."
        )
        self.browser = browser
    }

    public func stopDiscovery() {
        generation += 1
        browser?.stop()
        browser = nil
        for service in resolving { service.stop() }
        resolving = []
        probeTask?.cancel()
        probeTask = nil
        isScanning = false
    }

    /// Bonjour refresh plus the Android-style /24 subnet probe on the
    /// default port. Bounded: 32 concurrent connections, 180 ms each.
    public func rescan(port: Int = Int(ProtocolConstants.defaultPort)) {
        startDiscovery()
        probeTask?.cancel()
        generation += 1
        let gen = generation
        hosts.removeAll { $0.name.hasPrefix("WiFi Host") }
        isScanning = true
        probeTask = Task { [weak self] in
            guard let self, self.generation == gen else { return }
            let localIp = Self.localWifiIPv4()
            self.localWifiIp = localIp
            if let localIp, let prefix = localIp.split(separator: ".").dropLast().joined(separator: ".").nilIfEmpty {
                let candidates = (1...254)
                    .map { "\(prefix).\($0)" }
                    .filter { $0 != localIp }
                var index = 0
                while index < candidates.count && !Task.isCancelled {
                    let batch = Array(candidates[index..<min(index + 32, candidates.count)])
                    index += batch.count
                    let found = await withTaskGroup(of: DiscoveredHost?.self) { group in
                        for candidate in batch {
                            group.addTask {
                                await Self.probe(address: candidate, port: port)
                                    ? DiscoveredHost(name: "WiFi Host (\(candidate))", address: candidate, port: port)
                                    : nil
                            }
                        }
                        var results: [DiscoveredHost] = []
                        for await result in group {
                            if let host = result { results.append(host) }
                        }
                        return results
                    }
                    if self.generation == gen {
                        for host in found { upsert(host) }
                    }
                }
            }
            if !Task.isCancelled && self.generation == gen {
                self.isScanning = false
            }
        }
    }

    private func upsert(_ host: DiscoveredHost) {
        if let index = hosts.firstIndex(where: { $0.id == host.id }) {
            // Prefer a real Bonjour name over the probe's placeholder.
            if hosts[index].name.hasPrefix("WiFi Host") || !host.name.hasPrefix("WiFi Host") {
                hosts[index] = host
            }
        } else {
            hosts.append(host)
            hosts.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
    }

    private func remove(name: String) {
        hosts.removeAll { $0.name == name }
    }

    private nonisolated static func probe(address: String, port: Int) async -> Bool {
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { return false }
        let connection = NWConnection(host: NWEndpoint.Host(address), port: nwPort, using: .tcp)
        let queue = DispatchQueue(label: "gamepad.probe")
        return await withCheckedContinuation { continuation in
            let box = ResumeOnceBox(continuation)
            connection.stateUpdateHandler = { [weak connection] state in
                switch state {
                case .ready:
                    box.resume(true)
                    connection?.stateUpdateHandler = nil
                    connection?.cancel()
                case .failed, .cancelled:
                    box.resume(false)
                    connection?.stateUpdateHandler = nil
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 0.18) { [weak connection] in
                box.resume(false)
                connection?.stateUpdateHandler = nil
                connection?.cancel()
            }
        }
    }

    public nonisolated static func localWifiIPv4() -> String? {
        var interfaces: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&interfaces) == 0, let first = interfaces else { return nil }
        defer { freeifaddrs(interfaces) }
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        var fallback: String?
        while let current = pointer {
            defer { pointer = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_RUNNING) != 0,
                  (flags & IFF_LOOPBACK) == 0,
                  let ifName = current.pointee.ifa_name,
                  let address = current.pointee.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET) else {
                continue
            }
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(
                address,
                socklen_t(address.pointee.sa_len),
                &hostname,
                socklen_t(hostname.count),
                nil,
                0,
                NI_NUMERICHOST
            ) == 0 else {
                continue
            }
            let ip = String(cString: hostname)
            guard QrPairingParser.isPrivateOrLinkLocalHost(ip) else { continue }
            let name = String(cString: ifName)
            if name.hasPrefix("awdl") || name.hasPrefix("llw")
                || name.hasPrefix("utun") || name.hasPrefix("pdp_ip") {
                continue
            }
            if name == "en0" { return ip }
            if name == "en1" { fallback = ip }
            else if fallback == nil { fallback = ip }
        }
        return fallback
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// Resumes a checked continuation exactly once from any queue.
final class ResumeOnceBox<T> {
    private var continuation: CheckedContinuation<T, Never>?
    private let lock = NSLock()

    init(_ continuation: CheckedContinuation<T, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: T) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }
}

extension HostDiscoveryManager: NetServiceBrowserDelegate, NetServiceDelegate {
    public nonisolated func netServiceBrowser(
        _ browser: NetServiceBrowser,
        didFind service: NetService,
        moreComing: Bool
    ) {
        Task { @MainActor in
            service.delegate = self
            self.resolving.append(service)
            service.resolve(withTimeout: 5)
        }
    }

    public nonisolated func netServiceBrowser(
        _ browser: NetServiceBrowser,
        didRemove service: NetService,
        moreComing: Bool
    ) {
        let name = service.name
        Task { @MainActor in
            self.remove(name: name)
        }
    }

    public nonisolated func netServiceBrowser(
        _ browser: NetServiceBrowser,
        didNotSearch errorDict: [String: NSNumber]
    ) {
        Task { @MainActor in
            self.discoveryError = "Bonjour discovery failed. Allow Local Network access for GamePad Remote in iOS Settings, or enter the host IP manually."
        }
    }

    public nonisolated func netServiceDidResolveAddress(_ sender: NetService) {
        let name = sender.name
        let port = sender.port
        let addresses = sender.addresses ?? []
        Task { @MainActor in
            self.resolving.removeAll { $0 === sender }
            // Prefer IPv4: hosts listen on IPv4 and reply-port learning is
            // simplest there; IPv6 unique/link-local still works as fallback.
            let sorted = addresses.sorted { lhs, rhs in
                let l = Self.ipString(fromSockaddrData: lhs) ?? ""
                let r = Self.ipString(fromSockaddrData: rhs) ?? ""
                return l.contains(".") && !r.contains(".")
            }
            for data in sorted {
                if let ip = Self.ipString(fromSockaddrData: data),
                   ip.contains("."),
                   QrPairingParser.isPrivateOrLinkLocalHost(ip) {
                    self.upsert(DiscoveredHost(
                        name: QrPairingParser.sanitizeName(name),
                        address: ip,
                        port: port > 0 ? port : Int(ProtocolConstants.defaultPort)
                    ))
                    return
                }
            }
        }
    }

    public nonisolated func netService(
        _ sender: NetService,
        didNotResolve errorDict: [String: NSNumber]
    ) {
        Task { @MainActor in
            self.resolving.removeAll { $0 === sender }
        }
    }

    private static func ipString(fromSockaddrData data: Data) -> String? {
        data.withUnsafeBytes { raw -> String? in
            guard let base = raw.baseAddress else { return nil }
            let sockaddrPtr = base.assumingMemoryBound(to: sockaddr.self)
            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(
                sockaddrPtr,
                socklen_t(data.count),
                &hostname,
                socklen_t(hostname.count),
                nil,
                0,
                NI_NUMERICHOST
            ) == 0 else {
                return nil
            }
            return String(cString: hostname)
        }
    }
}
